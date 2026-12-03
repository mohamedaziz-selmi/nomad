import 'package:nomad_core/nomad_core.dart';

/// English date/time formatting for the Journey (24 h, as the prototype).
/// Kickers are upper-cased by the mono styles, so these return sentence case.
abstract final class JourneyFormat {
  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  static DateTime dayOf(DateTime t) => DateTime(t.year, t.month, t.day);
  static bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
  static int daysBetween(DateTime a, DateTime b) => dayOf(b).difference(dayOf(a)).inHours ~/ 24;

  /// "Sat 10 Oct"
  static String day(DateTime d) => '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';

  /// "10–12 Oct", "30 Sep – 2 Oct"
  static String range(DateTime a, DateTime b) {
    if (a.month == b.month && a.year == b.year) {
      return a.day == b.day ? '${a.day} ${_months[a.month - 1]}' : '${a.day}–${b.day} ${_months[a.month - 1]}';
    }
    return '${a.day} ${_months[a.month - 1]} – ${b.day} ${_months[b.month - 1]}';
  }

  /// "16:00"
  static String time(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  /// "16:00–18:30", "07:40", "All day", "16–19 Nov" (a trip or stay over
  /// several days), "Sat 10 Oct 22:00 – Mon 12 Oct 06:00" (timed, a day or more).
  static String span(TimelineEntry e) {
    final s = e.start;
    final end = e.end;
    if (e.allDay) {
      // All-day entries end at midnight after their last day.
      if (s == null || end == null || !end.isAfter(s.add(const Duration(days: 1)))) return 'All day';
      return range(s, end.subtract(const Duration(days: 1)));
    }
    if (s == null) return 'No date';
    if (end == null) return time(s);
    if (end.difference(s) >= const Duration(hours: 24)) return '${day(s)} ${time(s)} – ${day(end)} ${time(end)}';
    return '${time(s)}–${time(end)}';
  }

  /// "1 h 48 m", "25 m", "2 d 3 h"
  static String duration(Duration d) {
    final m = d.inMinutes;
    if (m < 60) return '${m < 1 ? 1 : m} m';
    if (d.inHours < 24) return m % 60 == 0 ? '${d.inHours} h' : '${d.inHours} h ${m % 60} m';
    final h = d.inHours % 24;
    return h == 0 ? '${d.inDays} d' : '${d.inDays} d $h h';
  }

  /// Overlap badge: "1 h", "30 min"
  static String overlap(Duration d) => d.inMinutes < 60 ? '${d.inMinutes} min' : duration(d);

  /// Spoken form for screen readers: "16:00 to 18:30".
  static String spokenSpan(TimelineEntry e) => span(e).replaceAll('–', ' to ');
}
