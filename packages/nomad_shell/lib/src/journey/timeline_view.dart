import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'package:nomad_core/nomad_core.dart';

import '../services/shell_services.dart';
import 'carry_lookup.dart';
import 'timeline_column.dart';
import 'timeline_model.dart';
import 'timeline_rows.dart';

/// The Journey line with P2 motion (handoff §7):
///
/// * Focus — tapping a future stop expands it into the FocusCard (280 ms) and a
///   dashed current flows Now → stop for 4 cycles (0.8 s each), then rests as a
///   static meadow segment. A new focus retargets from current values.
/// * Reorganisation — when module data changes, removed rows collapse and
///   inserted rows expand (450 ms, 35 ms stagger top → bottom), rows that change
///   order glide to their new place, and the Now headline crossfades.
/// * Reduced motion — no flow, no glide; changes cut and changed rows are tinted
///   `state.selected.bg` for 1 s.
class TimelineView extends StatefulWidget {
  const TimelineView({
    super.key,
    required this.rows,
    required this.now,
    required this.onFocus,
    required this.onOpen,
    required this.carry,
    this.nowKey,
    this.highlight,
  });

  final List<TimelineRow> rows;
  final DateTime now;
  final ValueChanged<String> onFocus;
  final ValueChanged<String> onOpen;
  final CarryLookup carry;

  /// Attached to the Now row (anchoring, tap-tab-to-Now).
  final GlobalKey? nowKey;

  /// Row key tinted `state.selected.bg` (reverse flight, 2.8 s; the caller times it).
  final String? highlight;

  @override
  State<TimelineView> createState() => _TimelineViewState();
}

class _Slot {
  _Slot(this.row, this.presence);

  TimelineRow row;
  final AnimationController presence;
  bool exiting = false;
}

class _TimelineViewState extends State<TimelineView> with TickerProviderStateMixin {
  late final AnimationController _flow = AnimationController(vsync: this, duration: const Duration(milliseconds: 800))
    ..addStatusListener((_) {
      if (mounted) setState(() {});
    });
  late final AnimationController _moves = AnimationController(vsync: this, value: 1);
  late List<_Slot> _slots = [for (final r in widget.rows) _Slot(r, _presence(1))];
  final Set<String> _tinted = {};
  final List<Timer> _timers = [];

  AnimationController _presence(double value) => AnimationController(vsync: this, value: value);

  @override
  void didUpdateWidget(TimelineView old) {
    super.didUpdateWidget(old);
    final motion = NomadMotion.of(context);
    _moves.duration = motion.driftMedium;

    final oldFocus = old.rows.where((r) => r.focus).firstOrNull?.key;
    final newFocus = widget.rows.where((r) => r.focus).firstOrNull?.key;
    if (newFocus != null && oldFocus != null && newFocus != oldFocus && !motion.reduced) {
      unawaited(_flow.repeat(count: 4).orCancel.catchError((Object _) {}));
    }

    final byKey = {for (final s in _slots) s.row.key: s};
    final newKeys = {for (final r in widget.rows) r.key};
    final next = <_Slot>[];
    final changed = <_Slot>[];
    for (final r in widget.rows) {
      final existing = byKey[r.key];
      if (existing != null && !existing.exiting) {
        if (existing.row.entry != r.entry && r.entry != null) changed.add(existing);
        existing.row = r;
        next.add(existing);
      } else {
        existing?.presence.dispose();
        final slot = _Slot(r, _presence(motion.reduced ? 1 : 0));
        changed.add(slot);
        next.add(slot);
      }
    }
    // Removed rows stay in place while they collapse.
    for (var i = 0; i < _slots.length; i++) {
      final s = _slots[i];
      if (newKeys.contains(s.row.key)) continue;
      if (motion.reduced) {
        s.presence.dispose();
        continue;
      }
      if (!s.exiting) {
        s.exiting = true;
        changed.add(s);
      }
      final prevKey = i == 0 ? null : _slots[i - 1].row.key;
      final at = prevKey == null ? 0 : next.indexWhere((x) => x.row.key == prevKey) + 1;
      next.insert(at.clamp(0, next.length), s);
    }
    _slots = next;

    if (motion.reduced) {
      for (final s in changed) {
        _tint(s.row.key);
      }
      return;
    }
    // 35 ms stagger, top to bottom.
    changed.sort((a, b) => _slots.indexOf(a).compareTo(_slots.indexOf(b)));
    for (var i = 0; i < changed.length; i++) {
      final s = changed[i];
      final enter = !s.exiting && s.presence.value < 1;
      if (!enter && !s.exiting) continue;
      _timers.add(
        Timer(motion.driftStagger * i, () {
          if (!mounted) return;
          if (s.exiting) {
            s.presence.animateTo(0, duration: motion.driftMedium, curve: motion.driftCurve).whenCompleteOrCancel(() {
              if (!mounted || !_slots.contains(s)) return;
              setState(() => _slots.remove(s));
              s.presence.dispose();
            });
          } else {
            s.presence.animateTo(1, duration: motion.driftMedium, curve: motion.driftCurve);
          }
        }),
      );
    }
  }

  void _tint(String key) {
    _tinted.add(key);
    _timers.add(
      Timer(const Duration(seconds: 1), () {
        if (mounted) setState(() => _tinted.remove(key));
      }),
    );
  }

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    for (final s in _slots) {
      s.presence.dispose();
    }
    _flow.dispose();
    _moves.dispose();
    super.dispose();
  }

  Widget _row(TimelineRow r) => switch (r.kind) {
    RowKind.past => PastRow(entry: r.entry!),
    RowKind.now => NowRow(key: widget.nowKey, info: r.now!),
    RowKind.stop => Builder(
      builder: (context) {
        final kit = ShellScope.of(context).kit;
        final ref = r.entry!.carryRef;
        return ListenableBuilder(
          listenable: Listenable.merge([widget.carry, kit]),
          builder: (context, _) => StopRow(
            row: r,
            now: widget.now,
            carry: ref == null ? null : widget.carry.itemFor(ref),
            carried: ref != null && kit.isShownCarried(ref),
            markKey: ref == null ? null : kit.markKey(ref),
            onCarry: ref == null ? null : (button) => ShellHost.maybeOf(context)?.carry(ref, from: button),
            onFocus: () => widget.onFocus(r.key),
            onOpen: widget.onOpen,
          ),
        );
      },
    ),
    RowKind.undated => UndatedRow(entry: r.entry!, onOpen: widget.onOpen),
    RowKind.day => DayRow(label: r.label!),
    RowKind.end => EndRow(label: r.label!),
  };

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final l = NomadLayout.of(context);
    final motion = NomadMotion.of(context);
    return TimelineColumn(
      style: TimelinePathStyle(
        x: l.pathColumn / 2,
        travelled: c.pathTravelled,
        future: c.pathFuture,
        highlight: c.accentMeadow,
        nodeFill: c.surfaceGround,
        stopRing: c.inkSecondary,
        focusRing: c.accentMeadow,
        nowRing: c.accentNow,
        cancelledRing: c.lineStrong,
        pastFill: c.pathTravelled,
        tether: c.inkTertiary,
      ),
      flow: _flow,
      flowing: _flow.isAnimating && !motion.reduced,
      moves: motion.reduced ? null : _moves,
      children: [
        for (final s in _slots)
          TimelineSlot(
            key: ValueKey(s.row.key),
            spec: TimelineRows.specFor(s.row),
            child: RepaintBoundary(
              child: SizeTransition(
                sizeFactor: s.presence,
                alignment: Alignment.topLeft,
                child: FadeTransition(
                  opacity: s.presence,
                  child: IgnorePointer(
                    ignoring: s.exiting,
                    child: ColoredBox(
                      color: _tinted.contains(s.row.key) || widget.highlight == s.row.key
                          ? c.stateSelectedBg
                          : c.stateSelectedBg.withValues(alpha: 0),
                      child: _row(s.row),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
