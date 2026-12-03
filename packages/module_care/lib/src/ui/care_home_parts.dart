import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../check_in.dart';
import '../data/appointments.dart';
import '../data/care_models.dart';

/// The kinds of record Care keeps: one summary card on the home, one page each.
enum CareSection {
  card('Medical card', 'What a doctor or a paramedic needs first. The red SOS key shows it.'),
  medicines('Medicines', 'What you take, when, and what for. Each can remind you.'),
  contacts('Emergency contacts', 'The primary contact is the one the SOS screen calls and texts.'),
  plans('Care plans', 'What to do if something specific happens, step by step.'),
  appointments('Appointments', 'A doctor, a dentist, a vaccination. Reminded the day before and an hour before.'),
  journal('Health journal', 'What happened, when, where, what was done: for a doctor later.');

  const CareSection(this.title, this.about);
  final String title;
  final String about;
}

/// One kind of record on its own page: its rows, rebuilt when the store changes.
class CareSectionPage extends StatelessWidget {
  const CareSectionPage({
    super.key,
    required this.title,
    required this.about,
    required this.listenable,
    required this.rows,
  });

  final String title;
  final String about;
  final Listenable listenable;
  final List<Widget> Function(BuildContext context) rows;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    return Scaffold(
      backgroundColor: c.surfaceGround,
      body: ListenableBuilder(
        listenable: listenable,
        builder: (context, _) => CustomScrollView(
          slivers: [
            NomadSliverAppBar(kicker: 'Care', title: title, onBack: () => Navigator.of(context).maybePop()),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(m, 4, m, 40 + MediaQuery.paddingOf(context).bottom),
              sliver: SliverList.list(
                children: [
                  NomadText(about, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                  const SizedBox(height: 12),
                  ...rows(context),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A colour family for a tile or a record card, after the four nations (and
/// two more): each kind of help keeps its own hue everywhere in Care, so it is
/// found by colour as well as by word. Fire, air, water and earth are the
/// app's own accents; spirit and tea were picked in OKLCH at the same
/// lightness and chroma as those (dark L 0.78 C 0.13, light L 0.48 C 0.15).
enum CareTone {
  /// Urgent, the body: first aid, the medical card.
  fire,

  /// Time: appointments.
  air,

  /// Healing, people: hospitals, contacts.
  water,

  /// Remedies, steady ground: pharmacies, care plans.
  earth,

  /// What is written down: the doctor card, the journal.
  spirit,

  /// Watching over you: the safety check-in, medicines.
  tea;

  Color of(BuildContext context) {
    final c = context.nomadColors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return switch (this) {
      fire => c.signalSos,
      air => c.accentNow,
      water => c.accentArrow,
      earth => c.accentMeadow,
      spirit => dark ? const Color(0xFFB8A2F5) : const Color(0xFF6B45C4),
      tea => dark ? const Color(0xFF4FD3C4) : const Color(0xFF00796F),
    };
  }
}

@immutable
class CareTile {
  const CareTile({
    required this.icon,
    required this.label,
    required this.caption,
    required this.onTap,
    this.tone = CareTone.water,
  });

  final CareTone tone;

  final IconData icon;
  final String label;
  final String caption;
  final VoidCallback onTap;
}

/// The things done in a hurry, as large tiles: two across (one with very large text).
class CareTiles extends StatelessWidget {
  const CareTiles({super.key, required this.tiles});

  final List<CareTile> tiles;

  @override
  Widget build(BuildContext context) {
    final across = NomadLayout.of(context).largeText ? 1 : 2;
    const gap = 10.0;
    return LayoutBuilder(
      builder: (context, box) {
        final width = (box.maxWidth - gap * (across - 1)) / across;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [for (final t in tiles) SizedBox(width: width, child: _Tile(t))],
        );
      },
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.tile);

  final CareTile tile;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final radius = BorderRadius.circular(NomadRadiusTokens.card);
    final tone = tile.tone.of(context);
    return Semantics(
      button: true,
      label: '${tile.label}. ${tile.caption}',
      excludeSemantics: true,
      child: Material(
        color: Color.alphaBlend(tone.withValues(alpha: 0.06), c.surfaceCard),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: tone.withValues(alpha: 0.38)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: tile.onTap,
          splashColor: tone.withValues(alpha: 0.14),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 116),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _IconDisc(tile.icon, tile.tone),
                  const SizedBox(height: 10),
                  NomadText(tile.label, spec: NomadTypeTokens.titleM),
                  const SizedBox(height: 2),
                  NomadText(tile.caption, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _IconDisc extends StatelessWidget {
  const _IconDisc(this.icon, this.tone);

  final IconData icon;
  final CareTone tone;

  @override
  Widget build(BuildContext context) {
    final color = tone.of(context);
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: 0.16),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Icon(icon, size: 22, color: color),
    );
  }
}

/// One kind of record, summed up in a line; tapping opens its page. [onAdd]
/// is the shortcut that saves the extra tap ("Add a medicine").
class CareRecordCard extends StatelessWidget {
  const CareRecordCard({
    super.key,
    required this.icon,
    required this.title,
    required this.summary,
    required this.onTap,
    this.missing = false,
    this.addLabel,
    this.onAdd,
    this.tone = CareTone.water,
  });

  final CareTone tone;

  final IconData icon;
  final String title;
  final String summary;
  final VoidCallback onTap;

  /// Something a responder needs is not there yet: the summary says so in the alert colour.
  final bool missing;
  final String? addLabel;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final radius = BorderRadius.circular(NomadRadiusTokens.card);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: c.surfaceCard,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: c.lineStrong.withValues(alpha: 0.35)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              button: true,
              child: InkWell(
                onTap: onTap,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(14, 14, 10, onAdd == null ? 14 : 2),
                  child: Row(
                    children: [
                      _IconDisc(icon, tone),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            NomadText(title, spec: NomadTypeTokens.titleM),
                            const SizedBox(height: 2),
                            NomadText(
                              summary,
                              spec: NomadTypeTokens.bodyS,
                              color: missing ? c.signalSos : c.inkSecondary,
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right, color: c.inkTertiary),
                    ],
                  ),
                ),
              ),
            ),
            if (onAdd != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(68, 0, 8, 4),
                child: Semantics(
                  button: true,
                  child: InkWell(
                    onTap: onAdd,
                    borderRadius: BorderRadius.circular(8),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.add, size: 18, color: tone.of(context)),
                          const SizedBox(width: 6),
                          Flexible(
                            child: NomadText(addLabel ?? 'Add', spec: NomadTypeTokens.labelM, color: tone.of(context)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A dose still to take today: the medicine and its time ("14:00").
@immutable
class DoseDue {
  const DoseDue(this.medication, this.time, {required this.late});

  final Medication medication;
  final String time;

  /// Its time has passed.
  final bool late;
}

/// Today's next dose of each medicine with set times: its first time not yet
/// ticked off ([takenToday] doses were logged today), the earliest first.
List<DoseDue> dosesDue(List<Medication> medications, DateTime now, int Function(String id) takenToday) {
  final hm = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  final due = <DoseDue>[
    for (final m in medications)
      if (!m.asNeeded && m.times.isNotEmpty && m.activeOn(now))
        if (takenToday(m.id) case final n when n < m.times.length)
          DoseDue(m, m.times[n], late: m.times[n].compareTo(hm) < 0),
  ];
  return due..sort((a, b) => a.time.compareTo(b.time));
}

/// "Today": the next doses (with Taken), an appointment within a day and a
/// half, a running safety check-in. Nothing to show: it takes no room.
class CareToday extends StatefulWidget {
  const CareToday({
    super.key,
    required this.doses,
    required this.appointment,
    required this.now,
    required this.checkIn,
    required this.onTaken,
    required this.onAppointment,
    required this.onCheckIn,
  });

  final List<DoseDue> doses;
  final Appointment? appointment;
  final DateTime now;
  final CheckInService checkIn;
  final ValueChanged<Medication> onTaken;
  final ValueChanged<Appointment> onAppointment;
  final VoidCallback onCheckIn;

  @override
  State<CareToday> createState() => _CareTodayState();
}

class _CareTodayState extends State<CareToday> with WidgetsBindingObserver {
  CheckIn? _running;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_look());
  }

  @override
  void didUpdateWidget(CareToday old) {
    super.didUpdateWidget(old);
    unawaited(_look());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_look());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _look() async {
    CheckIn? c;
    try {
      c = await widget.checkIn.current();
    } catch (_) {
      // No phone side (tests, desktop): no check-in to show.
    }
    if (mounted && (c?.deadline != _running?.deadline || c?.state != _running?.state)) setState(() => _running = c);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final a = widget.appointment;
    final running = _running;
    final doses = widget.doses.take(3).toList();
    if (doses.isEmpty && a == null && running == null) return const SizedBox.shrink();
    String hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: NomadCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NomadText('Today', spec: NomadTypeTokens.labelKicker, color: c.inkTertiary),
            const SizedBox(height: 4),
            if (running != null)
              NomadLinkRow(
                title: switch (running.state) {
                  CheckInState.waiting => 'Safety check-in · back by ${hm(running.deadline)}',
                  CheckInState.due => 'Are you safe?',
                  CheckInState.sent => '${running.contact} was texted',
                },
                value: switch (running.state) {
                  CheckInState.waiting => 'Tap when you are back',
                  CheckInState.due => '${running.contact} is texted at ${hm(running.textAt)}',
                  CheckInState.sent => 'Tap "I\'m safe" when you can',
                },
                missing: running.state != CheckInState.waiting,
                onTap: widget.onCheckIn,
              ),
            for (final d in doses)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          NomadText([d.medication.name, ?d.medication.dose].join(' · '), spec: NomadTypeTokens.titleM),
                          NomadText(
                            d.late ? 'Was due at ${d.time}' : 'At ${d.time}',
                            spec: NomadTypeTokens.bodyS,
                            color: d.late ? c.signalSos : c.inkSecondary,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Semantics(
                      label: 'Taken: ${d.medication.name}',
                      excludeSemantics: true,
                      child: NomadButton.secondary(
                        label: 'Taken',
                        compact: true,
                        onPressed: () => widget.onTaken(d.medication),
                      ),
                    ),
                  ],
                ),
              ),
            if (a != null)
              NomadLinkRow(
                title: a.title,
                value: [appointmentWhen(a.at, widget.now), ?a.doctor, ?a.place].join(' · '),
                onTap: () => widget.onAppointment(a),
              ),
          ],
        ),
      ),
    );
  }
}
