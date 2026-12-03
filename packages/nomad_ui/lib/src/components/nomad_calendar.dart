import 'package:flutter/material.dart';

import '../icons/nomad_icon.dart';
import '../text/nomad_text.dart';
import '../theme/nomad_motion.dart';
import '../theme/nomad_space.dart';
import '../theme/nomad_theme.dart';
import '../tokens/nomad_tokens.g.dart';
import 'nomad_button.dart';
import 'nomad_sheet.dart';

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];
const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// Month grid with single-date or range selection (shared component for
/// Bookings, Events and "Add a date"). Adapted from the hotel calendar in
/// Best-Flutter-UI-Templates (MIT), rebuilt on NOMAD tokens: Monday-first,
/// 48 dp rows, range band in `state.selected.bg`, ends in `action.primary`,
/// today ringed in `accent.now`, months slide with Drift.
class NomadRangeCalendar extends StatefulWidget {
  const NomadRangeCalendar({
    super.key,
    required this.onChanged,
    required this.today,
    this.start,
    this.end,
    this.firstDate,
    this.lastDate,
    this.range = true,
  });

  final void Function(DateTime? start, DateTime? end) onChanged;
  final DateTime today;
  final DateTime? start;
  final DateTime? end;
  final DateTime? firstDate;
  final DateTime? lastDate;

  /// False: pick one date.
  final bool range;

  @override
  State<NomadRangeCalendar> createState() => _NomadRangeCalendarState();
}

class _NomadRangeCalendarState extends State<NomadRangeCalendar> {
  late DateTime _month = DateTime((widget.start ?? widget.today).year, (widget.start ?? widget.today).month);
  late DateTime? _start = widget.start == null ? null : _day(widget.start!);
  late DateTime? _end = widget.end == null ? null : _day(widget.end!);
  int _direction = 1;

  bool _enabled(DateTime d) =>
      (widget.firstDate == null || !d.isBefore(_day(widget.firstDate!))) &&
      (widget.lastDate == null || !d.isAfter(_day(widget.lastDate!)));

  void _tap(DateTime d) {
    setState(() {
      if (!widget.range) {
        _start = d;
        _end = null;
      } else if (_start == null || _end != null || d.isBefore(_start!)) {
        _start = d;
        _end = null;
      } else {
        _end = d;
      }
    });
    widget.onChanged(_start, _end);
  }

  void _shift(int months) => setState(() {
    _direction = months;
    _month = DateTime(_month.year, _month.month + months);
  });

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final motion = NomadMotion.of(context);
    final canBack =
        widget.firstDate == null ||
        DateTime(_month.year, _month.month).isAfter(DateTime(widget.firstDate!.year, widget.firstDate!.month));
    final canNext =
        widget.lastDate == null ||
        DateTime(_month.year, _month.month).isBefore(DateTime(widget.lastDate!.year, widget.lastDate!.month));

    Widget arrow({required bool next, required bool enabled}) => Semantics(
      button: true,
      enabled: enabled,
      label: next ? 'Next month' : 'Previous month',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => _shift(next ? 1 : -1) : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.3,
          child: SizedBox.square(
            dimension: 48,
            child: Center(
              child: Transform.flip(
                flipX: next,
                child: NomadIcon(NomadGlyphs.back, size: 20, color: c.inkPrimary),
              ),
            ),
          ),
        ),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            arrow(next: false, enabled: canBack),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: NomadText(
                  '${_months[_month.month - 1]} ${_month.year}',
                  spec: NomadTypeTokens.titleL,
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            arrow(next: true, enabled: canNext),
          ],
        ),
        const SizedBox(height: 4),
        ExcludeSemantics(
          child: Row(
            children: [
              for (final d in _days)
                Expanded(
                  child: NomadText(
                    d.substring(0, 1),
                    spec: NomadTypeTokens.labelMicro,
                    color: c.inkTertiary,
                    textAlign: TextAlign.center,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        ClipRect(
          child: AnimatedSwitcher(
            duration: motion.reduced ? Duration.zero : motion.driftShort,
            switchInCurve: motion.driftCurve,
            switchOutCurve: motion.driftCurve,
            transitionBuilder: (child, animation) {
              final incoming = child.key == ValueKey(_month);
              final dx = (incoming ? 1 : -1) * _direction * 0.25;
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween(begin: Offset(dx, 0), end: Offset.zero).animate(animation),
                  child: child,
                ),
              );
            },
            child: _MonthGrid(
              key: ValueKey(_month),
              month: _month,
              today: _day(widget.today),
              start: _start,
              end: _end,
              enabled: _enabled,
              onTap: _tap,
            ),
          ),
        ),
      ],
    );
  }
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    super.key,
    required this.month,
    required this.today,
    required this.start,
    required this.end,
    required this.enabled,
    required this.onTap,
  });

  final DateTime month;
  final DateTime today;
  final DateTime? start;
  final DateTime? end;
  final bool Function(DateTime) enabled;
  final ValueChanged<DateTime> onTap;

  @override
  Widget build(BuildContext context) {
    final first = DateTime(month.year, month.month);
    final lead = first.weekday - 1; // Monday-first
    final gridStart = first.subtract(Duration(days: lead));
    return Column(
      children: [
        for (var w = 0; w < 6; w++)
          Row(
            children: [
              for (var d = 0; d < 7; d++)
                Expanded(child: _cell(context, DateTime(gridStart.year, gridStart.month, gridStart.day + w * 7 + d))),
            ],
          ),
      ],
    );
  }

  Widget _cell(BuildContext context, DateTime day) {
    final c = context.nomadColors;
    final inMonth = day.month == month.month;
    final ok = enabled(day);
    final isStart = start != null && day == start;
    final isEnd = end != null && day == end;
    final inRange = start != null && end != null && day.isAfter(start!) && day.isBefore(end!);
    final isToday = day == today;
    final edge = isStart || isEnd;

    final bandLeft = (inRange || (isEnd && start != null)) && day.weekday != DateTime.monday;
    final bandRight = (inRange || (isStart && end != null)) && day.weekday != DateTime.sunday;

    final label = [
      '${_days[day.weekday - 1]} ${day.day} ${_months[day.month - 1]} ${day.year}',
      if (isToday) 'today',
      if (isStart) end == null ? 'selected' : 'start of range',
      if (isEnd) 'end of range',
      if (inRange) 'in range',
    ].join(', ');

    return Semantics(
      button: true,
      enabled: ok,
      selected: edge || inRange,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: ok ? () => onTap(day) : null,
        child: SizedBox(
          height: NomadSizeTokens.minTouch,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Range band: each half fills when the range continues that way.
              if (bandLeft || bandRight)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 4,
                  bottom: 4,
                  child: Row(
                    children: [
                      Expanded(child: ColoredBox(color: bandLeft ? c.stateSelectedBg : const Color(0x00000000))),
                      Expanded(child: ColoredBox(color: bandRight ? c.stateSelectedBg : const Color(0x00000000))),
                    ],
                  ),
                ),
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: edge ? c.actionPrimaryBg : null,
                  border: isToday && !edge ? Border.all(color: c.accentNow, width: 1.5) : null,
                ),
                child: Opacity(
                  opacity: !ok ? 0.3 : (inMonth ? 1 : 0.45),
                  child: NomadText(
                    '${day.day}',
                    spec: NomadTypeTokens.bodyM.copyWith(weight: edge || isToday ? 700 : 500, maxScale: 1.3),
                    color: edge ? c.actionPrimaryFg : c.inkPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Date range in a NOMAD sheet: summary, calendar, Clear / Apply.
/// Returns null when dismissed. With `range: false` the result's start == end.
Future<DateTimeRange?> showNomadDateRangeSheet({
  required BuildContext context,
  required DateTime today,
  String title = 'Choose dates',
  DateTime? start,
  DateTime? end,
  DateTime? firstDate,
  DateTime? lastDate,
  bool range = true,
}) {
  return showNomadSheet<DateTimeRange>(
    context: context,
    builder: (context) => _RangeSheet(
      title: title,
      today: today,
      start: start,
      end: end,
      firstDate: firstDate,
      lastDate: lastDate,
      range: range,
    ),
  );
}

class _RangeSheet extends StatefulWidget {
  const _RangeSheet({
    required this.title,
    required this.today,
    this.start,
    this.end,
    this.firstDate,
    this.lastDate,
    required this.range,
  });

  final String title;
  final DateTime today;
  final DateTime? start;
  final DateTime? end;
  final DateTime? firstDate;
  final DateTime? lastDate;
  final bool range;

  @override
  State<_RangeSheet> createState() => _RangeSheetState();
}

class _RangeSheetState extends State<_RangeSheet> {
  late DateTime? _start = widget.start;
  late DateTime? _end = widget.end;
  int _gen = 0;

  String _fmt(DateTime d) => '${_days[d.weekday - 1].substring(0, 3)} ${d.day} ${_months[d.month - 1].substring(0, 3)}';

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    final summary = _start == null
        ? (widget.range ? 'Tap a start date' : 'Tap a date')
        : _end == null
        ? (widget.range ? '${_fmt(_start!)} · now tap an end date' : _fmt(_start!))
        : '${_fmt(_start!)} – ${_fmt(_end!)}';
    final ready = _start != null && (!widget.range || _end != null);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(m - 8, 4, m - 8, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(header: true, child: NomadText(widget.title, spec: NomadTypeTokens.displayS)),
                const SizedBox(height: 4),
                Semantics(
                  liveRegion: true,
                  child: NomadText(summary, spec: NomadTypeTokens.monoM, color: c.inkSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          NomadRangeCalendar(
            key: ValueKey(_gen),
            today: widget.today,
            start: _start,
            end: _end,
            firstDate: widget.firstDate,
            lastDate: widget.lastDate,
            range: widget.range,
            onChanged: (s, e) => setState(() {
              _start = s;
              _end = e;
            }),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                NomadButton.ghost(
                  label: 'Clear',
                  onPressed: _start == null
                      ? null
                      : () => setState(() {
                          _start = _end = null;
                          _gen++;
                        }),
                ),
                const Spacer(),
                NomadButton(
                  label: 'Apply',
                  onPressed: ready
                      ? () => Navigator.of(context).pop(DateTimeRange(start: _start!, end: _end ?? _start!))
                      : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
