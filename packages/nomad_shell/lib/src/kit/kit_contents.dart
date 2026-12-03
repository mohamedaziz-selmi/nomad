import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../journey/carry_lookup.dart';
import '../journey/journey_format.dart';
import 'kit_controller.dart';

enum KitSection { neededNext, today, tomorrow, always }

@immutable
class KitRowData {
  const KitRowData({required this.ref, required this.item, this.entry});

  final CarryRef ref;

  /// Null = the module no longer has it ("No longer available").
  final CarryItem? item;

  /// The line entry this item belongs to, if any.
  final TimelineEntry? entry;
}

/// Sorts carried refs into the Kit's fixed sections (handoff §6 KitSheet):
/// Needed next (the earliest upcoming stop that has carried items) · Today ·
/// Tomorrow · Always packed. Items not on the line use their section hint.
Map<KitSection, List<KitRowData>> kitSections({
  required List<CarryRef> refs,
  required CarryLookup lookup,
  required List<TimelineEntry> entries,
  required DateTime now,
}) {
  final byRef = <CarryRef, TimelineEntry>{
    for (final e in entries)
      if (e.carryRef != null && e.start != null && e.status != TimelineStatus.cancelled) e.carryRef!: e,
  };
  final upcoming = [
    for (final r in refs)
      if (byRef[r] case final e? when !e.start!.isBefore(now.subtract(const Duration(minutes: 15)))) e,
  ]..sort((a, b) => a.start!.compareTo(b.start!));
  final next = upcoming.firstOrNull;

  final out = {for (final s in KitSection.values) s: <KitRowData>[]};
  for (final ref in refs) {
    final item = lookup.itemFor(ref); // starts resolving if needed
    if (!lookup.isKnown(ref)) continue; // still loading: the sheet rebuilds when it arrives
    final entry = byRef[ref];
    final row = KitRowData(ref: ref, item: item, entry: entry);
    KitSection section;
    if (entry != null && next != null && entry.start == next.start) {
      section = KitSection.neededNext;
    } else if (entry != null && JourneyFormat.sameDay(entry.start!, now)) {
      section = KitSection.today;
    } else if (entry != null && JourneyFormat.daysBetween(now, entry.start!) == 1) {
      section = KitSection.tomorrow;
    } else {
      section = switch (item?.section) {
        CarrySection.always => KitSection.always,
        CarrySection.tomorrow => KitSection.tomorrow,
        _ => KitSection.today,
      };
    }
    out[section]!.add(row);
  }
  return out;
}

/// The Kit's scrolling body.
class KitContents extends StatelessWidget {
  const KitContents({
    super.key,
    required this.kit,
    required this.entries,
    required this.now,
    required this.onReveal,
    required this.bottomReserve,
  });

  final KitController kit;
  final List<TimelineEntry> entries;
  final DateTime now;
  final ValueChanged<CarryRef> onReveal;
  final double bottomReserve;

  static const _labels = {
    KitSection.neededNext: 'Needed next · from your line',
    KitSection.today: 'Today',
    KitSection.tomorrow: 'Tomorrow',
    KitSection.always: 'Always packed',
  };

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return ListenableBuilder(
      listenable: Listenable.merge([kit, kit.lookup]),
      builder: (context, _) {
        final sections = kitSections(refs: kit.store.refs, lookup: kit.lookup, entries: entries, now: now);
        final empty = sections.values.every((l) => l.isEmpty);
        return ListView(
          primary: false,
          padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + bottomReserve),
          children: [
            if (empty)
              Container(
                padding: const EdgeInsets.only(top: 16),
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: c.lineStrong)),
                ),
                child: const NomadEmptyState(
                  title: 'Nothing carried yet.',
                  message:
                      'Carry a ticket or booking from your line and it waits here, on this phone, '
                      'ready to show offline.',
                ),
              ),
            for (final s in KitSection.values)
              if (sections[s]!.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.only(top: 12),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: c.lineStrong)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: NomadText(
                          _labels[s]!,
                          spec: NomadTypeTokens.labelMicro,
                          color: s == KitSection.neededNext ? c.accentMeadow : c.inkTertiary,
                        ),
                      ),
                      for (final row in sections[s]!) _KitRow(row: row, kit: kit, onReveal: () => onReveal(row.ref)),
                    ],
                  ),
                ),
            const SizedBox(height: 16),
            Center(
              child: NomadText(
                'Stored on this phone · works offline',
                spec: NomadTypeTokens.labelMicro,
                color: c.inkTertiary,
                textAlign: TextAlign.center,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _KitRow extends StatelessWidget {
  const _KitRow({required this.row, required this.kit, required this.onReveal});

  final KitRowData row;
  final KitController kit;
  final VoidCallback onReveal;

  Future<void> _confirmRemove(BuildContext context, String title) => showNomadDialog<void>(
    context: context,
    title: 'Remove from kit?',
    body: '$title stays in its module. Only the kit copy goes.',
    primaryLabel: 'Remove',
    onPrimary: () => kit.uncarry(row.ref),
    secondaryLabel: 'Keep',
  );

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final item = row.item;
    final entry = row.entry;

    if (item == null) {
      return _frame(
        context,
        tile: const KitTokenTile(hollow: true),
        title: NomadText('No longer available', spec: NomadTypeTokens.titleM, color: c.inkSecondary),
        meta: '${row.ref.moduleId} · removed in its module',
        action: NomadButton(
          label: 'Remove',
          variant: NomadButtonVariant.destructive,
          compact: true,
          onPressed: () => kit.uncarry(row.ref),
        ),
      );
    }

    final referenceOnly = item.availability == CarryAvailability.referenceOnly;
    final domain = entry?.domainLabel ?? item.moduleId;
    final meta = [
      domain,
      if (referenceOnly) 'online only · reference saved' else item.referenceCode,
      if (entry?.start case final s?) JourneyFormat.time(s),
    ].join(' · ');
    final provider = kit.lookup.providerFor(row.ref);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: () => _confirmRemove(context, item.title),
      child: _frame(
        context,
        tile: KitTokenTile(hollow: referenceOnly),
        title: NomadText(item.title, spec: NomadTypeTokens.bodyM.copyWith(weight: 600)),
        meta: meta,
        onLine: entry == null
            ? null
            : Semantics(
                button: true,
                label: 'Show on your line, ${JourneyFormat.time(entry.start!)}',
                excludeSemantics: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onReveal,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 32),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      widthFactor: 1,
                      child: NomadText(
                        'On your line · ${JourneyFormat.time(entry.start!)}',
                        spec: NomadTypeTokens.bodyS.copyWith(weight: 600),
                        color: c.stateSelectedFg,
                      ),
                    ),
                  ),
                ),
              ),
        action: NomadButton.secondary(
          label: referenceOnly ? 'Open online' : 'Show',
          compact: true,
          onPressed: provider == null ? null : () => provider.show(context, row.ref),
        ),
      ),
    );
  }

  Widget _frame(
    BuildContext context, {
    required Widget tile,
    required Widget title,
    required String meta,
    Widget? onLine,
    required Widget action,
  }) {
    final c = context.nomadColors;
    // Row actions wrap below the text at large text sizes (handoff §4).
    final large = NomadLayout.of(context).largeText;
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        title,
        const SizedBox(height: 3),
        NomadText(meta, spec: NomadTypeTokens.labelMicro.copyWith(tracking: 0.04), color: c.inkTertiary),
        ?onLine,
        if (large) ...[const SizedBox(height: 4), action],
      ],
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 58),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            tile,
            const SizedBox(width: 12),
            Expanded(child: texts),
            if (!large) ...[const SizedBox(width: 8), action],
          ],
        ),
      ),
    );
  }
}
