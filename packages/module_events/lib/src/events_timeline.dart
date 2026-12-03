import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';

import 'event_form.dart';
import 'models.dart';
import 'repository.dart';

/// The account's planned events and activities on the Journey line.
///
/// Reads the phone's events database; emits again after every event write and
/// whenever the signed-in account changes. Without an account the events of
/// "offline" use are shown, as in the Events tab.
class EventsTimeline implements TimelineSource {
  EventsTimeline(this.repository, {this.session});

  final EventsRepository repository;
  final ValueListenable<NomadSession?>? session;

  static const moduleId = 'events';

  String get _userId => session?.value?.userId ?? 'offline';

  @override
  Stream<List<TimelineEntry>> entriesBetween(DateTime from, DateTime to) => Stream.multi((c) {
    var live = true;
    var asked = 0;
    Future<void> emit() async {
      final ticket = ++asked;
      try {
        await repository.init();
        final events = await repository.list(_userId);
        // A newer reload (another write, another account) wins.
        if (live && ticket == asked) c.add(entriesFor(events, from, to));
      } catch (e, s) {
        if (live && ticket == asked) c.addError(e, s);
      }
    }

    void reload() => unawaited(emit());
    final sub = repository.changes.listen((_) => reload());
    session?.addListener(reload);
    reload();
    c.onCancel = () {
      live = false;
      session?.removeListener(reload);
      return sub.cancel();
    };
  });

  /// Events that overlap [from]–[to]. Pure: same events, same entries.
  static List<TimelineEntry> entriesFor(List<NomadEvent> events, DateTime from, DateTime to) => [
    for (final e in events)
      if (e.startsAt.isBefore(to) && e.endsAt.isAfter(from)) _entry(e),
  ];

  static TimelineEntry _entry(NomadEvent e) {
    final place = e.location.split(',').first.trim();
    return TimelineEntry(
      id: '$moduleId:${e.id}',
      moduleId: moduleId,
      title: e.title,
      subtitle: [e.type.label, if (e.location.trim().isNotEmpty) e.location.trim()].join(' · '),
      start: e.startsAt,
      end: e.endsAt.isAfter(e.startsAt) ? e.endsAt : null,
      status: switch (e.status) {
        NomadEventStatus.cancelled => TimelineStatus.cancelled,
        NomadEventStatus.planned => TimelineStatus.tentative,
        NomadEventStatus.confirmed || NomadEventStatus.completed => TimelineStatus.confirmed,
      },
      domainLabel: 'Events · ${e.type.label}',
      deepLink: '/events',
      place: place.isEmpty ? null : place,
    );
  }
}
