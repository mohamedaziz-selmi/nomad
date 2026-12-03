import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';

import 'event_form.dart' show NomadEventTypeLabel;
import 'models.dart';
import 'repository.dart';

/// Phone notifications before the signed-in person's events: an hour before.
/// Planned again after every change to the events (on this phone or from sync) and when someone else signs in; signing
/// out clears them, since they name what the person planned.
class EventReminders {
  EventReminders(this.repository, this.reminders, this.session, {DateTime Function() clock = DateTime.now})
    : _clock = clock;

  final EventsRepository repository;
  final DatedReminders reminders;
  final ValueListenable<NomadSession?> session;
  final DateTime Function() _clock;

  static const before = Duration(hours: 1);

  /// Nearest first; Android keeps a limited number of alarms per app.
  static const maxPlanned = 40;
  static String group(String userId) => 'events.$userId';

  String? _planned;
  StreamSubscription<void>? _changes;
  Timer? _debounce;

  void start() {
    _changes = repository.changes.listen((_) => _soon());
    session.addListener(_soon);
    _soon();
  }

  void _soon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 1), () => unawaited(_plan()));
  }

  static List<DatedReminder> remindersFor(List<NomadEvent> events, DateTime now) {
    final upcoming =
        events
            .where((e) => e.status != NomadEventStatus.cancelled && e.status != NomadEventStatus.completed)
            .map((e) => (e, e.startsAt.subtract(before)))
            .where((pair) => pair.$2.isAfter(now))
            .toList()
          ..sort((a, b) => a.$2.compareTo(b.$2));
    String hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    return [
      for (final (event, at) in upcoming.take(maxPlanned))
        DatedReminder(
          id: event.id,
          title: '${event.title} in 1 hour',
          body: [
            '${event.type.label} · ${hm(event.startsAt)}',
            if (event.location.trim().isNotEmpty) event.location.trim(),
          ].join(' · '),
          at: at,
        ),
    ];
  }

  Future<void> _plan() async {
    final s = session.value;
    final userId = s == null || s.offline ? null : s.userId;
    try {
      if (_planned != null && _planned != userId) await reminders.plan(group(_planned!), const []);
      _planned = userId;
      if (userId == null) return;
      final planned = remindersFor(await repository.list(userId), _clock());
      await reminders.plan(group(userId), planned);
      if (planned.isNotEmpty && !await reminders.allowed()) await reminders.ask();
    } catch (e) {
      debugPrint('NOMAD events: reminders not planned ($e)');
    }
  }

  void dispose() {
    _debounce?.cancel();
    unawaited(_changes?.cancel());
    session.removeListener(_soon);
  }
}
