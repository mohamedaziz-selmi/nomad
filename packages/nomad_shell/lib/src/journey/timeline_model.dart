import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';

import 'journey_format.dart';

enum RowKind { past, now, stop, undated, day, end }

/// Path style for the half of the line above / below a row's node.
enum PathZone { none, travelled, future, highlighted, stitched }

@immutable
class OverlapInfo {
  const OverlapInfo(this.duration, this.other);

  final Duration duration;
  final TimelineEntry other;
}

@immutable
class NowInfo {
  const NowInfo({required this.time, required this.headline, required this.sentence});

  final DateTime time;
  final String headline;
  final String sentence;
}

/// One row of the Journey line (handoff §6 JourneyTimeline).
@immutable
class TimelineRow {
  const TimelineRow({
    required this.key,
    required this.kind,
    this.entry,
    this.label,
    this.now,
    this.focus = false,
    this.ongoing = false,
    this.overlap,
    this.strand = StrandPart.none,
    this.above = PathZone.future,
    this.below = PathZone.future,
  });

  /// Stable across rebuilds (entry id, `now`, `day:…`, `end`).
  final String key;
  final RowKind kind;
  final TimelineEntry? entry;

  /// Day divider / end label.
  final String? label;
  final NowInfo? now;
  final bool focus;
  final bool ongoing;
  final OverlapInfo? overlap;
  final StrandPart strand;
  final PathZone above;
  final PathZone below;

  bool get cancelled => entry?.status == TimelineStatus.cancelled;

  TimelineRow copyWith({PathZone? above, PathZone? below, StrandPart? strand}) => TimelineRow(
    key: key,
    kind: kind,
    entry: entry,
    label: label,
    now: now,
    focus: focus,
    ongoing: ongoing,
    overlap: overlap,
    strand: strand ?? this.strand,
    above: above ?? this.above,
    below: below ?? this.below,
  );

  @override
  bool operator ==(Object other) =>
      other is TimelineRow &&
      other.key == key &&
      other.kind == kind &&
      other.entry == entry &&
      other.label == label &&
      other.focus == focus &&
      other.ongoing == ongoing &&
      other.overlap?.duration == overlap?.duration &&
      other.now?.headline == now?.headline &&
      other.now?.sentence == now?.sentence;

  @override
  int get hashCode => Object.hash(key, kind, entry, label, focus, ongoing, overlap?.duration, now?.headline);
}

/// Second strand drawn beside overlapping rows.
enum StrandPart { none, start, middle, end }

/// Builds the rows for the Journey line. Pure: same input, same rows.
abstract final class TimelineModel {
  /// Cancelled entries stay visible for 24 h (handoff §9.1). The contract has no
  /// cancellation time, so this counts from the entry's start.
  static const cancelledVisibleFor = Duration(hours: 24);

  /// Travelling: today's past rows, Now, then upcoming stops by day, undated
  /// records at the end of today, an end marker.
  static List<TimelineRow> travelling(JourneySnapshot snap, DateTime now, {String? focusId}) {
    final today = JourneyFormat.dayOf(now);
    final entries = [
      for (final e in snap.entries)
        if (!e.start!.isBefore(today) || _endOf(e).isAfter(now))
          if (e.status != TimelineStatus.cancelled || now.difference(e.start!) < cancelledVisibleFor) e,
    ];
    final live = [
      for (final e in entries)
        if (e.status != TimelineStatus.cancelled) e,
    ];
    final overlaps = _overlaps(live);

    final past = <TimelineEntry>[];
    final ongoing = <TimelineEntry>[];
    final future = <TimelineEntry>[];
    for (final e in entries) {
      final s = e.start!;
      if (s.isAfter(now)) {
        future.add(e);
      } else if (e.end != null && e.end!.isAfter(now) && e.status != TimelineStatus.cancelled) {
        ongoing.add(e);
      } else {
        past.add(e);
      }
    }

    final next = future.where((e) => e.status != TimelineStatus.cancelled).firstOrNull;
    final focusEntry = future.where((e) => e.id == focusId && e.status != TimelineStatus.cancelled).firstOrNull ?? next;

    final rows = <TimelineRow>[
      for (final e in past) TimelineRow(key: e.id, kind: RowKind.past, entry: e),
      for (final e in ongoing)
        TimelineRow(key: e.id, kind: RowKind.stop, entry: e, ongoing: true, overlap: overlaps[e.id]),
      TimelineRow(key: 'now', kind: RowKind.now, now: _nowInfo(now, ongoing, next)),
    ];

    var undatedPlaced = false;
    void placeUndated() {
      if (undatedPlaced) return;
      undatedPlaced = true;
      for (final u in snap.undated) {
        rows.add(TimelineRow(key: u.id, kind: RowKind.undated, entry: u));
      }
    }

    DateTime day = today;
    for (final e in future) {
      final d = JourneyFormat.dayOf(e.start!);
      if (d != day) {
        placeUndated();
        day = d;
        final label = JourneyFormat.daysBetween(today, d) == 1
            ? 'Tomorrow · ${JourneyFormat.day(d)}'
            : JourneyFormat.day(d);
        rows.add(TimelineRow(key: 'day:${d.toIso8601String()}', kind: RowKind.day, label: label));
      }
      rows.add(TimelineRow(key: e.id, kind: RowKind.stop, entry: e, focus: e == focusEntry, overlap: overlaps[e.id]));
    }
    placeUndated();
    final end = snap.lastDay;
    rows.add(
      TimelineRow(
        key: 'end',
        kind: RowKind.end,
        label: end == null ? 'End of journey' : 'Journey ends · ${JourneyFormat.day(end)}',
      ),
    );
    return _paths(rows);
  }

  /// Preparing: a preview of the first day (no Now, no focus), then anything
  /// still without a date.
  static List<TimelineRow> firstDay(JourneySnapshot snap) {
    final start = snap.start;
    if (start == null) return const [];
    final rows = <TimelineRow>[
      TimelineRow(key: 'day:first', kind: RowKind.day, label: 'First day · ${JourneyFormat.day(start)}'),
      for (final e in snap.entries)
        if (JourneyFormat.sameDay(e.start!, start)) TimelineRow(key: e.id, kind: RowKind.stop, entry: e),
      for (final u in snap.undated) TimelineRow(key: u.id, kind: RowKind.undated, entry: u),
    ];
    return [for (final r in rows) r.copyWith(above: PathZone.future, below: PathZone.future)];
  }

  static DateTime _endOf(TimelineEntry e) => e.end ?? e.start!;

  /// Overlaps are computed by the shell, never declared (handoff §9.1).
  static Map<String, OverlapInfo> _overlaps(List<TimelineEntry> live) {
    final out = <String, OverlapInfo>{};
    for (var i = 0; i < live.length; i++) {
      for (var j = i + 1; j < live.length; j++) {
        final a = live[i], b = live[j];
        if (a.end == null || b.end == null || a.allDay || b.allDay) continue;
        final start = a.start!.isAfter(b.start!) ? a.start! : b.start!;
        final end = a.end!.isBefore(b.end!) ? a.end! : b.end!;
        final d = end.difference(start);
        if (d <= Duration.zero) continue;
        if ((out[a.id]?.duration ?? Duration.zero) < d) out[a.id] = OverlapInfo(d, b);
        if ((out[b.id]?.duration ?? Duration.zero) < d) out[b.id] = OverlapInfo(d, a);
      }
    }
    return out;
  }

  static NowInfo _nowInfo(DateTime now, List<TimelineEntry> allOngoing, TimelineEntry? next) {
    // A trip or stay over several days is "on" all along: it doesn't make the
    // traveller busy "until 00:00", so a timed stop (or the next one) speaks first.
    final ongoing = allOngoing.where((e) => !e.allDay).lastOrNull;
    if (ongoing != null) {
      return NowInfo(
        time: now,
        headline: 'Until ${JourneyFormat.time(ongoing.end!)}',
        sentence: '${ongoing.title} is on now.',
      );
    }
    if (next != null) {
      final s = next.start!;
      final when = JourneyFormat.sameDay(s, now)
          ? 'at ${JourneyFormat.time(s)}'
          : JourneyFormat.daysBetween(now, s) == 1
          ? 'tomorrow at ${JourneyFormat.time(s)}'
          : 'on ${JourneyFormat.day(s)} at ${JourneyFormat.time(s)}';
      return NowInfo(
        time: now,
        headline: '${JourneyFormat.duration(s.difference(now))} free',
        sentence: 'Until ${next.title} $when.',
      );
    }
    final span = allOngoing.lastOrNull;
    if (span != null && span.end != null) {
      final last = span.end!.subtract(const Duration(days: 1));
      return NowInfo(
        time: now,
        headline: 'Nothing else planned',
        sentence: JourneyFormat.sameDay(last, now)
            ? '${span.title} ends today.'
            : '${span.title} goes on until ${JourneyFormat.day(last)}.',
      );
    }
    return NowInfo(time: now, headline: 'Nothing else planned', sentence: 'The line ends here.');
  }

  /// Assigns path zones (travelled above Now, future below, highlighted between
  /// Now and the focus stop, stitched beside cancelled rows) and overlap strands.
  static List<TimelineRow> _paths(List<TimelineRow> rows) {
    final nowIndex = rows.indexWhere((r) => r.kind == RowKind.now);
    final focusIndex = rows.indexWhere((r) => r.focus);
    final out = <TimelineRow>[];
    for (var i = 0; i < rows.length; i++) {
      final r = rows[i];
      PathZone zone(bool upper) {
        final pos = upper ? i - 0.5 : i + 0.5;
        if (nowIndex >= 0 && pos < nowIndex) return PathZone.travelled;
        if (focusIndex > nowIndex && nowIndex >= 0 && pos > nowIndex && pos < focusIndex) return PathZone.highlighted;
        return PathZone.future;
      }

      var above = i == 0 ? PathZone.none : zone(true);
      var below = r.kind == RowKind.end ? PathZone.none : zone(false);
      if (r.cancelled) {
        above = PathZone.stitched;
        below = PathZone.stitched;
      }
      out.add(r.copyWith(above: above, below: below));
    }
    // Strands: consecutive stop rows that overlap each other.
    for (var i = 0; i < out.length; i++) {
      final o = out[i].overlap;
      if (o == null || out[i].kind != RowKind.stop) continue;
      final j = out.indexWhere((r) => r.entry?.id == o.other.id);
      if (j <= i) continue;
      out[i] = out[i].copyWith(strand: out[i].strand == StrandPart.end ? StrandPart.middle : StrandPart.start);
      for (var k = i + 1; k < j; k++) {
        out[k] = out[k].copyWith(strand: StrandPart.middle);
      }
      out[j] = out[j].copyWith(strand: StrandPart.end);
    }
    return out;
  }
}
