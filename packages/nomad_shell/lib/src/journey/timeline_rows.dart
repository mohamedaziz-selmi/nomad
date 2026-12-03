import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'journey_format.dart';
import 'timeline_column.dart';
import 'timeline_model.dart';

/// Row widgets for the Journey line (handoff §6 JourneyTimeline). Each row
/// pads its content past the path column; the column paints the line.
abstract final class TimelineRows {
  static RowPathSpec specFor(TimelineRow r) {
    final (PathNode node, double y, double? tether) = switch (r.kind) {
      RowKind.past => (PathNode.past, 17.0, null),
      RowKind.now => (PathNode.now, 28.0, null),
      RowKind.stop => (
        r.cancelled
            ? PathNode.cancelled
            : r.focus
            ? PathNode.focus
            : r.overlap != null
            ? PathNode.overlap
            : PathNode.stop,
        r.focus ? 27.0 : 17.0,
        null,
      ),
      RowKind.undated => (PathNode.none, 34.0, 34.0),
      RowKind.day => (PathNode.none, 19.0, null),
      RowKind.end => (PathNode.end, 16.0, null),
    };
    return RowPathSpec(
      id: r.key,
      node: node,
      nodeY: y,
      above: r.above,
      below: r.below,
      strand: r.strand,
      tetherY: tether,
    );
  }
}

/// Past (34 dp, 60 % opacity, filled node).
class PastRow extends StatelessWidget {
  const PastRow({super.key, required this.entry});

  final TimelineEntry entry;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final l = NomadLayout.of(context);
    final cancelled = entry.status == TimelineStatus.cancelled;
    return Semantics(
      label: '${JourneyFormat.spokenSpan(entry)}, ${entry.title}, ${entry.domainLabel.toLowerCase()}, done',
      excludeSemantics: true,
      child: Opacity(
        opacity: 0.6,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 34),
          child: Padding(
            padding: EdgeInsets.only(left: l.pathColumn, right: l.screenMargin),
            child: Row(
              children: [
                NomadText(
                  JourneyFormat.time(entry.start!),
                  spec: NomadTypeTokens.monoM.withSize(12),
                  color: c.inkSecondary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: NomadText(
                    entry.title,
                    spec: NomadTypeTokens.bodyM.copyWith(size: 14, weight: 500),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    decoration: cancelled ? TextDecoration.lineThrough : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Now: arrow node, free-time headline (`display.s`), one sentence.
class NowRow extends StatelessWidget {
  const NowRow({super.key, required this.info});

  final NowInfo info;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final l = NomadLayout.of(context);
    final motion = NomadMotion.of(context);
    return Semantics(
      container: true,
      label: 'Now, ${JourneyFormat.time(info.time)}. ${info.headline}. ${info.sentence}',
      excludeSemantics: true,
      child: Padding(
        padding: EdgeInsets.fromLTRB(l.pathColumn, 12, l.screenMargin, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NomadText('Now · ${JourneyFormat.time(info.time)}', spec: NomadTypeTokens.labelKicker, color: c.accentNow),
            const SizedBox(height: 3),
            // The headline recomputes with a 150 ms crossfade (handoff §7 P2).
            AnimatedSwitcher(
              duration: motion.reduced ? Duration.zero : motion.fade,
              layoutBuilder: (current, previous) =>
                  Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
              child: NomadText(info.headline, key: ValueKey(info.headline), spec: NomadTypeTokens.displayS),
            ),
            const SizedBox(height: 3),
            NomadText(info.sentence, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
          ],
        ),
      ),
    );
  }
}

/// Stop / focus stop / overlap / cancelled.
class StopRow extends StatelessWidget {
  const StopRow({
    super.key,
    required this.row,
    required this.now,
    required this.onFocus,
    required this.onOpen,
    this.carry,
    this.carried = false,
    this.onCarry,
    this.markKey,
  });

  final TimelineRow row;
  final DateTime now;
  final VoidCallback onFocus;
  final ValueChanged<String> onOpen;
  final CarryItem? carry;

  /// Shown as in the Kit (its token has landed).
  final bool carried;

  /// Carry tapped; the context is the button (flight origin).
  final ValueChanged<BuildContext>? onCarry;

  /// On the "In kit" mark: where the reverse flight lands.
  final GlobalKey? markKey;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final l = NomadLayout.of(context);
    final motion = NomadMotion.of(context);
    final e = row.entry!;
    final focus = row.focus;
    final cancelled = row.cancelled;
    final lifted = c.elevationLift.isNotEmpty;
    final referenceOnly = carry?.availability == CarryAvailability.referenceOnly;
    final until = e.start!.difference(now);
    final canCarry = e.carryRef != null && !cancelled && onCarry != null;

    final kicker = NomadText(
      '${row.ongoing ? 'On now · ' : ''}${JourneyFormat.span(e)} · ${e.domainLabel}',
      spec: NomadTypeTokens.labelKicker.copyWith(tracking: 0.04),
      color: focus ? c.accentMeadow : c.inkTertiary,
    );
    final countdown = focus && until > Duration.zero
        ? NomadText('In ${JourneyFormat.duration(until)}', spec: NomadTypeTokens.labelMicro, color: c.accentMeadow)
        : null;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // At large text the countdown goes under the time instead of squeezing it (handoff §4).
        if (l.largeText || countdown == null) ...[
          kicker,
          if (countdown != null) ...[const SizedBox(height: 2), countdown],
        ] else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: kicker),
              const SizedBox(width: 8),
              Flexible(child: countdown),
            ],
          ),
        const SizedBox(height: 3),
        NomadText(
          e.title,
          spec: NomadTypeTokens.titleM,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          color: cancelled ? c.inkSecondary : null,
          decoration: cancelled ? TextDecoration.lineThrough : null,
        ),
        if (e.subtitle case final sub?) ...[
          const SizedBox(height: 2),
          NomadText(
            sub,
            spec: NomadTypeTokens.bodyS,
            color: c.inkSecondary,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
        if (cancelled || row.overlap != null || referenceOnly) ...[
          const SizedBox(height: 7),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (cancelled) const StatusBadge(kind: StatusBadgeKind.cancelled, label: 'Cancelled'),
              if (row.overlap case final o? when !cancelled)
                StatusBadge(
                  kind: StatusBadgeKind.overlap,
                  label: 'Overlaps ${JourneyFormat.overlap(o.duration)} · with ${o.other.title}',
                ),
              if (referenceOnly)
                NomadText('Opens online only · reference saved', spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
            ],
          ),
        ],
        if ((focus && e.primaryAction != null) || canCarry) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (focus && e.primaryAction != null)
                NomadButton(
                  label: e.primaryAction!.label,
                  compact: true,
                  onPressed: () => onOpen(e.primaryAction!.route),
                ),
              if (canCarry)
                carried
                    ? InKitMark(key: markKey, referenceOnly: referenceOnly)
                    : Builder(builder: (button) => CarryButton(onPressed: () => onCarry!(button))),
            ],
          ),
        ],
      ],
    );

    Widget card = AnimatedContainer(
      duration: motion.driftShort,
      curve: motion.driftCurve,
      padding: focus ? const EdgeInsets.fromLTRB(14, 12, 12, 12) : EdgeInsets.zero,
      decoration: BoxDecoration(
        color: focus ? c.surfaceCard : c.surfaceCard.withValues(alpha: 0),
        borderRadius: BorderRadius.circular(NomadRadiusTokens.focusCard),
        boxShadow: focus && lifted ? c.elevationLift : null,
        border: Border.all(color: focus && !lifted ? c.lineHairline : c.lineHairline.withValues(alpha: 0)),
      ),
      child: MotionSize(
        duration: motion.driftShort,
        curve: motion.driftCurve,
        alignment: Alignment.topLeft,
        child: content,
      ),
    );
    if (cancelled) card = Transform.translate(offset: const Offset(8, 0), child: card);

    final spoken = [
      JourneyFormat.spokenSpan(e),
      e.title,
      e.domainLabel.toLowerCase(),
      if (cancelled) 'cancelled',
      if (row.overlap case final o?) 'overlaps ${o.other.title}',
      if (focus && until > Duration.zero) 'in ${JourneyFormat.duration(until)}',
      if (referenceOnly) 'opens online only',
      if (carried) 'in your kit',
    ].join(', ');

    return Semantics(
      button: !cancelled,
      selected: focus,
      label: spoken,
      onLongPressHint: 'Open in module',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: cancelled ? null : onFocus,
        onLongPress: () => onOpen(e.deepLink),
        child: Padding(padding: EdgeInsets.fromLTRB(l.pathColumn, 6, l.screenMargin, 12), child: card),
      ),
    );
  }
}

/// No date → beside the line with a dotted tether and "Add a date".
class UndatedRow extends StatelessWidget {
  const UndatedRow({super.key, required this.entry, required this.onOpen});

  final TimelineEntry entry;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final l = NomadLayout.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(l.pathColumn + 12, 4, l.screenMargin, 14),
      child: NomadOutlineCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NomadText('No date · ${entry.domainLabel}', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
            const SizedBox(height: 3),
            NomadText(entry.title, spec: NomadTypeTokens.titleM),
            const SizedBox(height: 2),
            NomadText(
              entry.subtitle ?? 'Stays beside the line until it has a date.',
              spec: NomadTypeTokens.bodyS,
              color: c.inkSecondary,
            ),
            const SizedBox(height: 8),
            NomadButton.secondary(label: 'Add a date', compact: true, onPressed: () => onOpen(entry.deepLink)),
          ],
        ),
      ),
    );
  }
}

class DayRow extends StatelessWidget {
  const DayRow({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final l = NomadLayout.of(context);
    return Semantics(
      header: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 38),
        child: Padding(
          padding: EdgeInsets.only(left: l.pathColumn, right: l.screenMargin),
          child: Row(
            children: [
              Flexible(
                child: NomadText(label, spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
              ),
              const SizedBox(width: 10),
              Expanded(child: Container(height: 1, color: c.lineHairline)),
            ],
          ),
        ),
      ),
    );
  }
}

class EndRow extends StatelessWidget {
  const EndRow({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final l = NomadLayout.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(l.pathColumn, 8, l.screenMargin, 8),
      child: NomadText(label, spec: NomadTypeTokens.labelMicro, color: context.nomadColors.inkTertiary),
    );
  }
}
