import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';

enum MomentKind {
  /// Within two days of a journey.
  leaving,

  /// The phone is on a network in another country than its SIM's.
  arrived,

  /// Just back from a journey.
  home,
}

/// A moment Iroh brings up once: [id] is what he remembers having said.
@immutable
class Moment {
  const Moment(this.kind, this.id, {this.country, this.countryName, this.emergencyNumber});

  final MomentKind kind;
  final String id;

  /// [MomentKind.arrived]: where (ISO alpha-2), its name and emergency number.
  final String? country;
  final String? countryName;
  final String? emergencyNumber;
}

/// What's happening now, from the journey and where the phone is. Abroad wins
/// over the journey's state: a traveller who never planned anything in the
/// app still lands in a new country.
Moment? momentFor(ShellHost host) {
  final j = host.journey;
  final w = host.whereabouts;
  final net = w.network?.toUpperCase(), sim = w.sim?.toUpperCase();
  if (net != null && sim != null && net != sim && j.state != JourneyState.preparing) {
    final month = DateTime.now().toIso8601String().substring(0, 7);
    return Moment(
      MomentKind.arrived,
      'arrive:$net:${j.start?.millisecondsSinceEpoch ?? month}',
      country: net,
      countryName: w.countryName,
      emergencyNumber: w.emergencyNumber,
    );
  }
  return switch (j.state) {
    JourneyState.preparing => Moment(MomentKind.leaving, 'leave:${j.start?.millisecondsSinceEpoch}'),
    JourneyState.completed => Moment(MomentKind.home, 'home:${j.end?.millisecondsSinceEpoch}'),
    _ => null,
  };
}

/// "Augmentin · …, for 7 days", started on [since]: is the course over at [now]?
bool courseOver(String? schedule, DateTime since, DateTime now) {
  final m = RegExp(r'for (\d+) (day|days|week|weeks)\b', caseSensitive: false).firstMatch(schedule ?? '');
  if (m == null) return false;
  final n = int.parse(m[1]!);
  final days = m[2]!.toLowerCase().startsWith('week') ? n * 7 : n;
  return now.isAfter(since.add(Duration(days: days)));
}
