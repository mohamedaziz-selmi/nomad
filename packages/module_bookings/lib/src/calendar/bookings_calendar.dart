import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:table_calendar/table_calendar.dart';

import '../list_query.dart';
import '../reservation_pages.dart';
import '../trip_pack_pages.dart';

enum CalendarKind { transport, stay, trip }

/// One line of a day's agenda.
@immutable
class CalendarEntry {
  const CalendarEntry({required this.kind, required this.id, required this.title, required this.detail});

  final CalendarKind kind;

  /// The booking or trip it opens.
  final String id;
  final String title;
  final String detail;
}

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);

String _time(DateTime value) => '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

/// Every booking on the days it touches: departures (and arrivals on another
/// day), each night of a stay, each day of a trip. Cancelled ones are left out.
Map<DateTime, List<CalendarEntry>> bookingsByDay(TravelDataStore store) {
  final days = <DateTime, List<CalendarEntry>>{};
  void add(DateTime day, CalendarEntry entry) => days.putIfAbsent(_day(day), () => []).add(entry);

  for (final r in store.transportReservations) {
    if (r.status == ReservationStatus.cancelled) continue;
    final title = '${r.departure} → ${r.arrival}';
    add(
      r.departureDate,
      CalendarEntry(
        kind: CalendarKind.transport,
        id: r.id,
        title: title,
        detail: 'Departs ${_time(r.departureDate)} · ${r.transportType}',
      ),
    );
    if (!isSameDay(r.departureDate, r.arrivalDate)) {
      add(
        r.arrivalDate,
        CalendarEntry(kind: CalendarKind.transport, id: r.id, title: title, detail: 'Arrives ${_time(r.arrivalDate)}'),
      );
    }
  }
  for (final r in store.airbnbReservations) {
    if (r.status == ReservationStatus.cancelled) continue;
    final nights = r.nights;
    for (var i = 0; i <= nights && i <= 90; i++) {
      final detail = i == 0
          ? 'Check-in · ${r.location}'
          : i == nights
          ? 'Check-out'
          : 'Night ${i + 1} of $nights';
      add(
        r.checkIn.add(Duration(days: i)),
        CalendarEntry(kind: CalendarKind.stay, id: r.id, title: r.propertyName, detail: detail),
      );
    }
  }
  for (final t in store.tripPlans) {
    if (t.status == TripPlanStatus.cancelled) continue;
    final length = t.durationDays;
    for (var i = 0; i < length && i < 90; i++) {
      add(
        t.startDate.add(Duration(days: i)),
        CalendarEntry(
          kind: CalendarKind.trip,
          id: t.id,
          title: t.title,
          detail: 'Day ${i + 1} of $length · ${t.destination}',
        ),
      );
    }
  }
  return days;
}

/// The first day from [today] on that has something planned.
DateTime? nextBookedDay(Map<DateTime, List<CalendarEntry>> days, DateTime today) {
  final from = _day(today);
  final upcoming = days.keys.where((day) => !day.isBefore(from)).toList()..sort();
  return upcoming.firstOrNull;
}

/// "3 departures · 2 stays · 1 trip" for one month.
String monthSummary(Map<DateTime, List<CalendarEntry>> days, DateTime month) {
  final ids = <CalendarKind, Set<String>>{for (final kind in CalendarKind.values) kind: {}};
  days.forEach((day, entries) {
    if (day.year != month.year || day.month != month.month) return;
    for (final entry in entries) {
      if (entry.kind != CalendarKind.transport || entry.detail.startsWith('Departs')) ids[entry.kind]!.add(entry.id);
    }
  });
  String count(int n, String one, String many) => '$n ${n == 1 ? one : many}';
  final parts = [
    if (ids[CalendarKind.transport]!.isNotEmpty) count(ids[CalendarKind.transport]!.length, 'departure', 'departures'),
    if (ids[CalendarKind.stay]!.isNotEmpty) count(ids[CalendarKind.stay]!.length, 'stay', 'stays'),
    if (ids[CalendarKind.trip]!.isNotEmpty) count(ids[CalendarKind.trip]!.length, 'trip', 'trips'),
  ];
  return parts.isEmpty ? 'Nothing planned this month yet.' : parts.join(' · ');
}

/// The Bookings page's calendar: every booking on a month, the selected day's
/// agenda underneath, and a jump to the next thing planned.
class BookingsCalendarCard extends StatefulWidget {
  const BookingsCalendarCard({super.key, required this.store, this.today});

  final TravelDataStore store;

  /// Defaults to now; fixed in tests.
  final DateTime? today;

  @override
  State<BookingsCalendarCard> createState() => _BookingsCalendarCardState();
}

class _BookingsCalendarCardState extends State<BookingsCalendarCard> {
  late final DateTime _today = _day(widget.today ?? DateTime.now());
  late DateTime _focused = _today;
  late DateTime _selected = _today;
  CalendarFormat _format = CalendarFormat.month;

  Color _color(CalendarKind kind, NomadColors c) => switch (kind) {
    CalendarKind.transport => c.accentArrow,
    CalendarKind.stay => c.accentMeadow,
    CalendarKind.trip => c.accentNow,
  };

  IconData _icon(CalendarKind kind) => switch (kind) {
    CalendarKind.transport => Icons.flight_takeoff,
    CalendarKind.stay => Icons.bed_outlined,
    CalendarKind.trip => Icons.luggage_outlined,
  };

  void _open(CalendarEntry entry) {
    final store = widget.store;
    final Widget? page = switch (entry.kind) {
      CalendarKind.transport =>
        store.transportReservations
            .where((r) => r.id == entry.id)
            .map((r) => TransportReservationFormPage(existing: r))
            .firstOrNull,
      CalendarKind.stay =>
        store.airbnbReservations
            .where((r) => r.id == entry.id)
            .map((r) => AirbnbReservationFormPage(existing: r))
            .firstOrNull,
      CalendarKind.trip => TripPlanDetailsPage(tripId: entry.id),
    };
    if (page != null) Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final days = bookingsByDay(widget.store);
    final next = nextBookedDay(days, _today);
    final agenda = days[_day(_selected)] ?? const <CalendarEntry>[];
    final text = TextStyle(color: c.inkPrimary, fontSize: 14);

    return NomadCard(
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                NomadText('YOUR CALENDAR', spec: NomadTypeTokens.labelMicro, color: c.accentMeadow),
                NomadText(monthSummary(days, _focused), spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
              ],
            ),
          ),
          TableCalendar<CalendarEntry>(
            firstDay: DateTime(_today.year - 2),
            lastDay: DateTime(_today.year + 3, 12, 31),
            focusedDay: _focused,
            startingDayOfWeek: StartingDayOfWeek.monday,
            calendarFormat: _format,
            availableCalendarFormats: const {CalendarFormat.month: 'Month', CalendarFormat.twoWeeks: '2 weeks'},
            onFormatChanged: (format) => setState(() => _format = format),
            selectedDayPredicate: (day) => isSameDay(day, _selected),
            onDaySelected: (selected, focused) => setState(() {
              _selected = selected;
              _focused = focused;
            }),
            onPageChanged: (focused) => setState(() => _focused = focused),
            eventLoader: (day) => days[_day(day)] ?? const [],
            rowHeight: 44,
            headerStyle: HeaderStyle(
              titleCentered: true,
              formatButtonShowsNext: false,
              titleTextStyle: TextStyle(color: c.inkSecondary, fontSize: 14),
              formatButtonTextStyle: TextStyle(color: c.inkPrimary, fontSize: 12),
              formatButtonDecoration: BoxDecoration(
                border: Border.all(color: c.lineStrong),
                borderRadius: BorderRadius.circular(12),
              ),
              leftChevronIcon: Icon(Icons.chevron_left, color: c.inkPrimary),
              rightChevronIcon: Icon(Icons.chevron_right, color: c.inkPrimary),
            ),
            daysOfWeekStyle: DaysOfWeekStyle(
              weekdayStyle: TextStyle(color: c.inkTertiary, fontSize: 12),
              weekendStyle: TextStyle(color: c.inkTertiary, fontSize: 12),
            ),
            calendarStyle: CalendarStyle(
              outsideDaysVisible: false,
              defaultTextStyle: text,
              weekendTextStyle: text,
              todayTextStyle: text.copyWith(fontWeight: FontWeight.w700),
              todayDecoration: BoxDecoration(
                border: Border.all(color: c.accentMeadow, width: 1.5),
                shape: BoxShape.circle,
              ),
              selectedTextStyle: TextStyle(color: c.stateSelectedFg, fontWeight: FontWeight.w700),
              selectedDecoration: BoxDecoration(color: c.stateSelectedBg, shape: BoxShape.circle),
            ),
            calendarBuilders: CalendarBuilders(
              markerBuilder: (context, day, events) {
                if (events.isEmpty) return null;
                final kinds = {for (final e in events) e.kind}.toList()..sort((a, b) => a.index - b.index);
                return Positioned(
                  bottom: 4,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final kind in kinds)
                        Container(
                          width: 6,
                          height: 6,
                          margin: const EdgeInsets.symmetric(horizontal: 1),
                          decoration: BoxDecoration(color: _color(kind, c), shape: BoxShape.circle),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 6),
          // Legend
          Wrap(
            spacing: 14,
            alignment: WrapAlignment.center,
            children: [
              for (final (kind, label) in const [
                (CalendarKind.transport, 'Transport'),
                (CalendarKind.stay, 'Stays'),
                (CalendarKind.trip, 'Trips'),
              ])
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: _color(kind, c), shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 4),
                    NomadText(label, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NomadText(
                  isSameDay(_selected, _today) ? 'Today · ${formatDay(_selected)}' : formatDay(_selected),
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkTertiary,
                ),
                const SizedBox(height: 6),
                if (agenda.isEmpty)
                  NomadText('Nothing planned this day.', spec: NomadTypeTokens.bodyM, color: c.inkSecondary)
                else
                  for (final entry in agenda)
                    InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => _open(entry),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: _color(entry.kind, c).withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(_icon(entry.kind), size: 18, color: _color(entry.kind, c)),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  NomadText(entry.title, spec: NomadTypeTokens.bodyM),
                                  NomadText(entry.detail, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                                ],
                              ),
                            ),
                            Icon(Icons.chevron_right, size: 18, color: c.inkTertiary),
                          ],
                        ),
                      ),
                    ),
                if (next != null && !isSameDay(next, _selected)) ...[
                  const SizedBox(height: 8),
                  NomadButton.ghost(
                    label: 'Next up · ${formatDay(next)} · ${days[next]!.first.title}',
                    compact: true,
                    onPressed: () => setState(() {
                      _selected = next;
                      _focused = next;
                    }),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
