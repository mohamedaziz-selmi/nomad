import 'package:flutter/foundation.dart';

/// Times and dates read from how a schedule is said.
@immutable
class ScheduleGuess {
  const ScheduleGuess({this.times = const [], this.endDate, this.asNeeded = false});

  final List<String> times;
  final DateTime? endDate;
  final bool asNeeded;

  bool get isEmpty => times.isEmpty && endDate == null && !asNeeded;
}

String _hm(int h, int m) => '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';

/// "3 times a day, for 5 days" started [start] → 08:00, 14:00, 20:00 until day 5.
/// Waking hours (08:00–22:00) unless the text says otherwise; nothing guessed
/// from what it doesn't say.
ScheduleGuess guessSchedule(String? text, {required DateTime start}) {
  final t = ' ${(text ?? '').toLowerCase()} ';
  if (t.trim().isEmpty) return const ScheduleGuess();

  DateTime? end;
  final d = RegExp(r'for (\d+) (day|days|week|weeks)\b').firstMatch(t);
  if (d != null) {
    final n = int.parse(d[1]!);
    final days = d[2]!.startsWith('week') ? n * 7 : n;
    final s = DateTime(start.year, start.month, start.day);
    end = s.add(Duration(days: days - 1));
  }

  if (RegExp(r'when needed|as needed|if needed|in case of|when required|si besoin|en cas de').hasMatch(t)) {
    return ScheduleGuess(asNeeded: true, endDate: end);
  }

  List<String> times = const [];
  final every = RegExp(r'every (\d+) ?(?:hours|hrs|h)\b').firstMatch(t);
  final perDay = RegExp(r'(\d+) times? (?:a|per) day').firstMatch(t);
  if (every != null) {
    final h = int.parse(every[1]!);
    if (h >= 2 && h <= 24) times = [for (var x = 8; x < 8 + 24; x += h) _hm(x % 24, 0)]..sort();
  } else if (perDay != null || RegExp(r'\b(once|twice|three times|four times)\b').hasMatch(t)) {
    final n = perDay != null
        ? int.parse(perDay[1]!)
        : t.contains('twice')
        ? 2
        : t.contains('three times')
        ? 3
        : t.contains('four times')
        ? 4
        : 1;
    times = switch (n) {
      1 => [t.contains('night') || t.contains('evening') || t.contains('bedtime') ? '21:00' : '08:00'],
      2 => ['08:00', '20:00'],
      3 => ['08:00', '14:00', '20:00'],
      4 => ['08:00', '12:00', '16:00', '20:00'],
      _ => const [],
    };
  } else if (t.contains('morning') && (t.contains('evening') || t.contains('night'))) {
    times = ['08:00', '20:00'];
  } else if (RegExp(r'every morning|in the morning|each morning').hasMatch(t)) {
    times = ['08:00'];
  } else if (RegExp(r'at night|every evening|in the evening|bedtime|before bed').hasMatch(t)) {
    times = ['21:00'];
  } else if (RegExp(r'\bdaily\b|every day|each day|a day').hasMatch(t)) {
    times = ['08:00'];
  }
  return ScheduleGuess(times: times, endDate: end);
}
