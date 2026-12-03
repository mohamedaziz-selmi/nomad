import 'package:flutter/foundation.dart';

import '../contracts/timeline.dart';

/// The journey the Journey tab is about right now, derived from local dates
/// only (handoff §7 P3, §8). Recomputed on resume, on data change and as time
/// passes; never stored.
@immutable
class JourneySnapshot {
  const JourneySnapshot({
    required this.state,
    this.entries = const [],
    this.undated = const [],
    this.start,
    this.end,
    this.upcoming = const [],
  });

  final JourneyState state;

  /// Between journeys ([JourneyState.none]): the dated entries of the next
  /// journey, more than the preparing window away. Empty when none is planned.
  final List<TimelineEntry> upcoming;

  /// Dated entries of the current / next / just-completed journey, sorted by
  /// start. Includes cancelled entries that fall inside it (shown struck).
  final List<TimelineEntry> entries;

  /// Entries with no start date. Shown beside the line, never guessed.
  final List<TimelineEntry> undated;

  final DateTime? start;

  /// The instant the journey ends (exclusive: an all-day last stop ends at
  /// the next midnight). For labels use [lastDay].
  final DateTime? end;

  /// The calendar day the journey ends on ("Journey ends · Sun 11 Oct").
  DateTime? get lastDay {
    final s = start, e = end;
    if (e == null) return null;
    final midnight = e.hour == 0 && e.minute == 0 && e.second == 0 && e.millisecond == 0 && e.microsecond == 0;
    final d = midnight && s != null && e.isAfter(s) ? e.subtract(const Duration(hours: 12)) : e;
    return DateTime(d.year, d.month, d.day);
  }

  /// Places in visiting order, without repeats ("Lisbon", "Porto").
  List<String> get places {
    final out = <String>[];
    for (final e in entries) {
      final p = e.place;
      if (p != null && e.status != TimelineStatus.cancelled && (out.isEmpty || out.last != p)) out.add(p);
    }
    return out;
  }

  /// 1-based day of the journey for [now] (calendar days).
  int dayNumber(DateTime now) {
    final s = start;
    if (s == null) return 1;
    final a = DateTime(s.year, s.month, s.day);
    final b = DateTime(now.year, now.month, now.day);
    return b.difference(a).inHours ~/ 24 + 1;
  }
}

/// Journey rules (handoff §7 P3): none → preparing (≤ 48 h before the first
/// dated entry) → travelling → completed (until 24 h after the last) → none.
///
/// A journey is a run of dated, non-cancelled entries with no gap longer than
/// [gap] between one entry's end and the next one's start (shell rule; the
/// handoff doesn't define where one journey ends and the next begins).
///
/// An entry with no end time is not an instant: it lasts until the end of its
/// day, so a 10:00 walking tour doesn't "complete" the journey at 10:00.
JourneySnapshot deriveJourney(
  List<TimelineEntry> all,
  DateTime now, {
  Duration gap = const Duration(hours: 48),
  Duration preparing = const Duration(hours: 48),
  Duration completed = const Duration(hours: 24),
}) {
  if (all.isEmpty) return const JourneySnapshot(state: JourneyState.firstLaunch);
  final undated = [
    for (final e in all)
      if (e.isUndated) e,
  ];
  final dated = [
    for (final e in all)
      if (!e.isUndated && e.status != TimelineStatus.cancelled) e,
  ]..sort(_byStart);
  final cancelled = [
    for (final e in all)
      if (!e.isUndated && e.status == TimelineStatus.cancelled) e,
  ];

  // Group into journeys.
  final groups = <List<TimelineEntry>>[];
  DateTime? groupEnd;
  for (final e in dated) {
    final s = e.start!;
    if (groupEnd == null || s.difference(groupEnd) > gap) {
      groups.add([e]);
      groupEnd = _endOf(e);
    } else {
      groups.last.add(e);
      final end = _endOf(e);
      if (end.isAfter(groupEnd)) groupEnd = end;
    }
  }

  JourneySnapshot snap(JourneyState state, List<TimelineEntry> g) {
    final s = g.first.start!;
    final end = g.map(_endOf).reduce((a, b) => a.isAfter(b) ? a : b);
    final inside = [
      ...g,
      for (final c in cancelled)
        if (!c.start!.isBefore(s) && !c.start!.isAfter(end)) c,
    ]..sort(_byStart);
    return JourneySnapshot(state: state, entries: inside, undated: undated, start: s, end: end);
  }

  for (final g in groups) {
    final s = g.first.start!;
    final end = g.map(_endOf).reduce((a, b) => a.isAfter(b) ? a : b);
    if (!now.isBefore(s) && !now.isAfter(end)) return snap(JourneyState.travelling, g);
  }
  for (final g in groups) {
    final s = g.first.start!;
    if (s.isAfter(now) && s.difference(now) <= preparing) return snap(JourneyState.preparing, g);
  }
  for (final g in groups.reversed) {
    final end = g.map(_endOf).reduce((a, b) => a.isAfter(b) ? a : b);
    if (end.isBefore(now) && now.difference(end) <= completed) return snap(JourneyState.completed, g);
  }
  final next = groups.where((g) => g.first.start!.isAfter(now)).firstOrNull;
  return JourneySnapshot(state: JourneyState.none, undated: undated, upcoming: next ?? const []);
}

DateTime _endOf(TimelineEntry e) {
  final s = e.start!;
  return e.end ?? DateTime(s.year, s.month, s.day + 1);
}

int _byStart(TimelineEntry a, TimelineEntry b) {
  final c = a.start!.compareTo(b.start!);
  return c != 0 ? c : _endOf(a).compareTo(_endOf(b));
}
