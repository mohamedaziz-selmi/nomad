import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';

import 'models.dart';
import 'repository.dart';

/// Group alerts for the signed-in person, on the phone: a notification
/// 30 minutes before each meeting point that has a time.
/// Planned again after changes (here or from sync); signing out clears them.
class GroupAlerts {
  GroupAlerts(this.repository, this.session, {this.reminders});

  final GroupsRepository repository;
  final ValueListenable<NomadSession?> session;
  final DatedReminders? reminders;

  static const before = Duration(minutes: 30);
  static String group(String userId) => 'groups.meetings.$userId';

  String? _planned;
  Timer? _debounce;

  String? get _userId {
    final s = session.value;
    return s == null || s.offline ? null : s.userId;
  }

  void start() {
    repository.addListener(_soon);
    session.addListener(_soon);
    _soon();
  }

  void _soon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), () => unawaited(_plan()));
  }

  static List<DatedReminder> remindersFor(List<(MeetingPoint, String)> meetings, DateTime now) {
    String hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    return [
      for (final (point, groupName) in meetings)
        if (point.at case final at? when at.subtract(before).isAfter(now))
          DatedReminder(
            id: point.id,
            title: 'Meet in 30 minutes: ${point.name}',
            body: [groupName, hm(at.toLocal()), if (point.address.trim().isNotEmpty) point.address.trim()].join(' · '),
            at: at.subtract(before),
          ),
    ];
  }

  Future<void> _plan() async {
    final r = reminders;
    if (r == null) return;
    final userId = _userId;
    try {
      if (_planned != null && _planned != userId) await r.plan(group(_planned!), const []);
      _planned = userId;
      if (userId == null) return;
      final planned = remindersFor(await repository.upcomingMeetings(userId), DateTime.now());
      await r.plan(group(userId), planned);
      if (planned.isNotEmpty && !await r.allowed()) await r.ask();
    } catch (e) {
      debugPrint('NOMAD groups: meeting reminders not planned ($e)');
    }
  }

  void dispose() {
    _debounce?.cancel();
    repository.removeListener(_soon);
    session.removeListener(_soon);
  }
}
