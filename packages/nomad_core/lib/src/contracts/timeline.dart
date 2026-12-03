import 'package:flutter/foundation.dart';

import 'carry.dart';

/// A module's contribution to the Journey line (handoff §9.1).
abstract interface class TimelineSource {
  /// Local query; emits again whenever the module's data changes.
  Stream<List<TimelineEntry>> entriesBetween(DateTime from, DateTime to);
}

enum TimelineStatus {
  confirmed,
  tentative,

  /// Stays visible for 24 h, struck through.
  cancelled,
}

/// A labelled route, e.g. the FocusCard's "Show ticket".
@immutable
class EntryAction {
  const EntryAction({required this.label, required this.route});

  final String label;
  final String route;

  @override
  bool operator ==(Object other) => other is EntryAction && other.label == label && other.route == route;

  @override
  int get hashCode => Object.hash(label, route);
}

/// One stop on the line. Immutable. Overlaps are computed by the shell, not
/// declared by modules.
@immutable
class TimelineEntry {
  const TimelineEntry({
    required this.id,
    required this.moduleId,
    required this.title,
    required this.domainLabel,
    required this.deepLink,
    this.subtitle,
    this.start,
    this.end,
    this.allDay = false,
    this.status = TimelineStatus.confirmed,
    this.carryRef,
    this.primaryAction,
    this.place,
  });

  /// `moduleId:localId`, stable across edits.
  final String id;
  final String moduleId;

  /// Displayed up to 60 characters, then ellipsised.
  final String title;

  /// One line.
  final String? subtitle;

  /// Null start = undated: shown beside the line, never guessed.
  final DateTime? start;
  final DateTime? end;
  final bool allDay;
  final TimelineStatus status;

  /// e.g. "EVENTS · GROUPS".
  final String domainLabel;

  /// Enables the Carry button.
  final CarryRef? carryRef;

  /// Used by the FocusCard.
  final EntryAction? primaryAction;

  /// Long-press / open in module.
  final String deepLink;

  /// City or area this happens in ("Lisbon"), used for the Journey title and
  /// kicker. A plan, never a location. Contract addition (§9.1 has no place).
  final String? place;

  bool get isUndated => start == null;

  @override
  bool operator ==(Object other) =>
      other is TimelineEntry &&
      other.id == id &&
      other.moduleId == moduleId &&
      other.title == title &&
      other.subtitle == subtitle &&
      other.start == start &&
      other.end == end &&
      other.allDay == allDay &&
      other.status == status &&
      other.domainLabel == domainLabel &&
      other.carryRef == carryRef &&
      other.primaryAction == primaryAction &&
      other.deepLink == deepLink &&
      other.place == place;

  @override
  int get hashCode => Object.hash(
    id,
    moduleId,
    title,
    subtitle,
    start,
    end,
    allDay,
    status,
    domainLabel,
    carryRef,
    primaryAction,
    deepLink,
    place,
  );
}

/// Journey state, derived from local dates (handoff §7 P3).
enum JourneyState {
  /// No records at all: first launch.
  firstLaunch,

  /// Between journeys.
  none,

  /// ≤ 48 h before the first dated entry.
  preparing,
  travelling,

  /// Until 24 h after the last entry.
  completed,
}
