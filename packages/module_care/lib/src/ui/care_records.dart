import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../data/appointments.dart';
import '../data/care_models.dart';
import '../data/incidents.dart';
import 'care_home_parts.dart';
import 'care_widgets.dart';

/// What each kind of record looks like on its own page: not rows of text but
/// the thing itself. A medicine shows its day as doses to tick; an
/// appointment is a calendar leaf; the journal is a timeline; a plan is its
/// path of steps.

Color _severityColor(BuildContext context, Severity s) => switch (s) {
  Severity.severe => CareTone.fire.of(context),
  Severity.moderate => CareTone.air.of(context),
  Severity.mild => CareTone.earth.of(context),
};

/// The frame every record card shares: a tinted edge in the record's colour.
class _Frame extends StatelessWidget {
  const _Frame({required this.tone, required this.child, this.onTap});

  final Color tone;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        button: onTap != null,
        child: Material(
          color: Color.alphaBlend(tone.withValues(alpha: 0.05), c.surfaceCard),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(NomadRadiusTokens.card),
            side: BorderSide(color: tone.withValues(alpha: 0.32)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(onTap: onTap, splashColor: tone.withValues(alpha: 0.12), child: child),
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, this.color, {this.icon});

  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: color.withValues(alpha: 0.4)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 13, color: color), const SizedBox(width: 4)],
        Flexible(
          child: NomadText(text, spec: NomadTypeTokens.labelMicro, color: color),
        ),
      ],
    ),
  );
}

/// A row that does something ("Fill it in with Iroh", "On your lock screen"):
/// its sign in a disc, what it is, and where it stands.
class CareActionCard extends StatelessWidget {
  const CareActionCard({
    super.key,
    required this.icon,
    required this.tone,
    required this.title,
    required this.value,
    required this.onTap,
    this.attention = false,
  });

  final IconData icon;
  final CareTone tone;
  final String title;
  final String value;
  final VoidCallback onTap;

  /// Needs doing: the value is said in the alert colour.
  final bool attention;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final color = tone.of(context);
    return _Frame(
      tone: color,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: 0.16)),
              child: Icon(icon, size: 21, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NomadText(title, spec: NomadTypeTokens.titleM),
                  NomadText(value, spec: NomadTypeTokens.bodyS, color: attention ? c.signalSos : c.inkSecondary),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: c.inkTertiary),
          ],
        ),
      ),
    );
  }
}

/// The medical card at a glance: the blood type as a drop, allergies and
/// conditions as tags (an allergy's colour is how severe it is).
class VitalsBoard extends StatelessWidget {
  const VitalsBoard({super.key, required this.record, required this.onTap});

  final CareRecord record;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final fire = CareTone.fire.of(context);
    final blood = record.basics.bloodType;
    Widget group(String title, List<Widget> tags, String none) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        NomadText(title, spec: NomadTypeTokens.labelKicker, color: c.inkTertiary),
        const SizedBox(height: 6),
        if (tags.isEmpty)
          NomadText(none, spec: NomadTypeTokens.bodyS, color: c.signalSos)
        else
          Wrap(spacing: 6, runSpacing: 6, children: tags),
      ],
    );
    return _Frame(
      tone: fire,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 16, 12, 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Column(
              children: [
                SizedBox(
                  width: 76,
                  height: 92,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Icon(Icons.water_drop, size: 92, color: fire.withValues(alpha: blood == null ? 0.18 : 0.9)),
                      Padding(
                        padding: const EdgeInsets.only(top: 22),
                        child: NomadText(
                          blood ?? '?',
                          spec: NomadTypeTokens.titleL.withSize(blood != null && blood.length > 2 ? 19 : 23),
                          color: blood == null ? fire : const Color(0xFFFFFFFF),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                NomadText('Blood type', spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                if (blood == null) NomadText('Not added', spec: NomadTypeTokens.bodyS, color: c.signalSos),
              ],
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  group('Allergies', [
                    for (final a in record.allergies)
                      _Tag(
                        a.line,
                        _severityColor(context, a.severity ?? Severity.moderate),
                        icon: a.severity == Severity.severe ? Icons.warning_amber_rounded : null,
                      ),
                  ], 'None listed'),
                  const SizedBox(height: 14),
                  group('Conditions', [
                    for (final x in record.conditions) _Tag(x.name, CareTone.spirit.of(context)),
                  ], 'None listed'),
                  if (record.basics.notes case final n?) ...[
                    const SizedBox(height: 14),
                    NomadText('For a responder', spec: NomadTypeTokens.labelKicker, color: c.inkTertiary),
                    const SizedBox(height: 4),
                    NomadText(n, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                  ],
                ],
              ),
            ),
            Icon(Icons.edit_outlined, size: 18, color: c.inkTertiary),
          ],
        ),
      ),
    );
  }
}

/// A medicine as its day: each time is a dose, ticked once taken.
class MedicineCard extends StatelessWidget {
  const MedicineCard({
    super.key,
    required this.medicine,
    required this.takenToday,
    required this.now,
    required this.onTap,
    required this.onTaken,
    this.extra,
  });

  /// One more chip after the doses ("Carry in kit").
  final Widget? extra;

  final Medication medicine;
  final int takenToday;
  final DateTime now;
  final VoidCallback onTap;

  /// Ticks off the next dose; null when there is none left today.
  final VoidCallback? onTaken;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final tone = CareTone.tea.of(context);
    final m = medicine;
    final hm = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final timed = !m.asNeeded && m.times.isNotEmpty && m.activeOn(now);
    return _Frame(
      tone: tone,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: tone.withValues(alpha: 0.16)),
                  child: Icon(Icons.medication_outlined, size: 21, color: tone),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NomadText(m.name, spec: NomadTypeTokens.titleM),
                      NomadText(
                        [
                          ?m.dose,
                          if (m.asNeeded) 'when needed' else if (m.times.isEmpty) ?m.schedule,
                          if (m.reason case final why?) 'for ${why.toLowerCase()}',
                        ].join(' · '),
                        spec: NomadTypeTokens.bodyS,
                        color: c.inkSecondary,
                      ),
                    ],
                  ),
                ),
                if (m.remind)
                  Semantics(
                    label: 'Reminds you',
                    child: Icon(Icons.notifications_active_outlined, size: 18, color: tone),
                  ),
              ],
            ),
            if (timed || extra != null) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (timed)
                    for (final (i, t) in m.times.indexed)
                      _Dose(time: t, taken: i < takenToday, late: i >= takenToday && t.compareTo(hm) < 0, tone: tone),
                  if (timed && onTaken != null)
                    Semantics(
                      button: true,
                      label: 'Taken: ${m.name}',
                      excludeSemantics: true,
                      child: InkWell(
                        onTap: onTaken,
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 34),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: tone, borderRadius: BorderRadius.circular(20)),
                          child: NomadText('Taken', spec: NomadTypeTokens.labelM, color: c.surfaceGround),
                        ),
                      ),
                    ),
                  ?extra,
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Dose extends StatelessWidget {
  const _Dose({required this.time, required this.taken, required this.late, required this.tone});

  final String time;
  final bool taken;
  final bool late;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final color = taken ? tone : (late ? c.signalSos : c.inkSecondary);
    return Semantics(
      label: '$time, ${taken ? 'taken' : (late ? 'not taken yet' : 'to come')}',
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: NomadMotion.of(context).reduced ? Duration.zero : NomadMotionTokens.driftShort,
        constraints: const BoxConstraints(minHeight: 34),
        padding: const EdgeInsets.fromLTRB(8, 0, 12, 0),
        decoration: BoxDecoration(
          color: taken ? tone.withValues(alpha: 0.18) : null,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: taken ? 0.6 : 0.45)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(taken ? Icons.check_circle : Icons.radio_button_unchecked, size: 16, color: color),
            const SizedBox(width: 6),
            NomadText(time, spec: NomadTypeTokens.labelM, color: color),
          ],
        ),
      ),
    );
  }
}

/// A person to call: their initial, who they are, and whether SOS calls them.
class ContactCard extends StatelessWidget {
  const ContactCard({super.key, required this.contact, required this.onTap, this.extra});

  /// One more chip under the phone number ("Carry in kit").
  final Widget? extra;

  final CareContact contact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final tone = CareTone.water.of(context);
    final x = contact;
    return _Frame(
      tone: tone,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: tone.withValues(alpha: x.primary ? 0.9 : 0.16),
              ),
              child: NomadText(
                x.name.trim().isEmpty ? '?' : x.name.trim().characters.first.toUpperCase(),
                spec: NomadTypeTokens.titleL,
                color: x.primary ? c.surfaceGround : tone,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NomadText([x.name, ?x.relation].join(' · '), spec: NomadTypeTokens.titleM),
                  NomadText(
                    x.primary ? 'Primary · ${x.phone}' : x.phone,
                    spec: NomadTypeTokens.bodyS,
                    color: c.inkSecondary,
                  ),
                  if (x.primary || extra != null) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (x.primary) _Tag('SOS calls and texts them', tone, icon: Icons.sos_outlined),
                        ?extra,
                      ],
                    ),
                  ],
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: c.inkTertiary),
          ],
        ),
      ),
    );
  }
}

/// A plan as its path: one stone a step, and whether it has been checked.
class PlanCard extends StatelessWidget {
  const PlanCard({super.key, required this.plan, required this.now, required this.onTap});

  final CarePlan plan;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final tone = CareTone.earth.of(context);
    final p = plan;
    final shown = p.steps.length.clamp(0, 8);
    return _Frame(
      tone: tone,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: NomadText(p.title, spec: NomadTypeTokens.titleM)),
                Icon(Icons.chevron_right, color: c.inkTertiary),
              ],
            ),
            if (p.situation case final use?) NomadText(use, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
            const SizedBox(height: 10),
            // The path: numbered stones joined by a line.
            Row(
              children: [
                for (var i = 0; i < shown; i++) ...[
                  if (i > 0) Container(width: 10, height: 2, color: tone.withValues(alpha: 0.45)),
                  Container(
                    width: 24,
                    height: 24,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: tone.withValues(alpha: 0.16),
                      border: Border.all(color: tone.withValues(alpha: 0.55)),
                    ),
                    child: NomadText('${i + 1}', spec: NomadTypeTokens.labelMicro, color: tone),
                  ),
                ],
                if (p.steps.length > shown) ...[
                  const SizedBox(width: 6),
                  NomadText('+${p.steps.length - shown}', spec: NomadTypeTokens.labelMicro, color: tone),
                ],
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _Tag(CareFormat.count(p.steps.length, 'step'), tone),
                if (p.reviewed)
                  _Tag('Reviewed ${CareFormat.since(p.reviewedAt!, now)}', tone, icon: Icons.verified_outlined)
                else
                  _Tag('Not reviewed', c.signalSos, icon: Icons.error_outline),
                if (p.forEmergency && p.reviewed) _Tag('On the SOS screen', CareTone.fire.of(context)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// An appointment as a calendar leaf, with how far away it is.
class AppointmentCard extends StatelessWidget {
  const AppointmentCard({super.key, required this.appointment, required this.now, required this.onTap});

  final Appointment appointment;
  final DateTime now;
  final VoidCallback onTap;

  static const _months = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];

  /// "today", "tomorrow", "in 3 days", "in 2 weeks"; past: "3 days ago".
  static String away(DateTime at, DateTime now) {
    final days = DateTime(at.year, at.month, at.day).difference(DateTime(now.year, now.month, now.day)).inDays;
    String n(int v, String unit) => '$v $unit${v == 1 ? '' : 's'}';
    final far = days.abs();
    final span = far < 14 ? n(far, 'day') : (far < 60 ? n(far ~/ 7, 'week') : n(far ~/ 30, 'month'));
    return switch (days) {
      0 => at.isBefore(now) ? 'earlier today' : 'today',
      1 => 'tomorrow',
      -1 => 'yesterday',
      > 0 => 'in $span',
      _ => '$span ago',
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final a = appointment;
    final past = a.isPast(now);
    final tone = past ? c.inkTertiary : CareTone.air.of(context);
    final hm = '${a.at.hour.toString().padLeft(2, '0')}:${a.at.minute.toString().padLeft(2, '0')}';
    return _Frame(
      tone: tone,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
        child: Row(
          children: [
            // The leaf: the month on a band, the day large under it.
            Container(
              width: 54,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: tone.withValues(alpha: 0.55)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  Container(
                    width: double.infinity,
                    color: tone.withValues(alpha: past ? 0.25 : 0.9),
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    alignment: Alignment.center,
                    child: NomadText(
                      _months[a.at.month - 1],
                      spec: NomadTypeTokens.labelMicro,
                      color: past ? c.inkSecondary : c.surfaceGround,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: NomadText(
                      '${a.at.day}',
                      spec: NomadTypeTokens.displayS,
                      color: past ? c.inkSecondary : c.inkPrimary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NomadText(a.title, spec: NomadTypeTokens.titleM, color: past ? c.inkSecondary : null),
                  NomadText([hm, ?a.doctor, ?a.place].join(' · '), spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _Tag(away(a.at, now), tone, icon: past ? null : Icons.schedule),
                      if (a.remind && !past) _Tag('Reminds you', tone, icon: Icons.notifications_active_outlined),
                    ],
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: c.inkTertiary),
          ],
        ),
      ),
    );
  }
}

/// One entry of the health journal on its timeline: a dot in the colour of
/// how serious it was, joined to the next by a line.
class JournalEntry extends StatelessWidget {
  const JournalEntry({
    super.key,
    required this.incident,
    required this.when,
    required this.photos,
    required this.first,
    required this.last,
    required this.onTap,
  });

  final Incident incident;
  final String when;
  final int photos;
  final bool first;
  final bool last;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final i = incident;
    final color = _severityColor(context, i.severity);
    final line = c.lineStrong.withValues(alpha: 0.5);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 28,
            child: Column(
              children: [
                Container(width: 2, height: 22, color: first ? const Color(0x00000000) : line),
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i.status == IncidentStatus.resolved ? null : color,
                    border: Border.all(color: color, width: 2),
                  ),
                ),
                Expanded(child: Container(width: 2, color: last ? const Color(0x00000000) : line)),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: _Frame(
              tone: color,
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 8, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          NomadText(when, spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
                          const SizedBox(height: 2),
                          NomadText(i.title, spec: NomadTypeTokens.titleM),
                          if (i.place case final where?)
                            NomadText(where, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              _Tag(i.severity.label, color),
                              _Tag(i.status.label, i.status == IncidentStatus.resolved ? c.inkSecondary : color),
                              if (photos > 0)
                                _Tag(CareFormat.count(photos, 'photo'), c.inkSecondary, icon: Icons.photo_outlined),
                            ],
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
        ],
      ),
    );
  }
}

/// Nothing there yet: what this kind of record is for, drawn, with the way to start.
class CareEmpty extends StatelessWidget {
  const CareEmpty({super.key, required this.icon, required this.tone, required this.text});

  final IconData icon;
  final CareTone tone;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final color = tone.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Column(
        children: [
          Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: 0.1),
              border: Border.all(color: color.withValues(alpha: 0.35)),
            ),
            child: Icon(icon, size: 38, color: color),
          ),
          const SizedBox(height: 12),
          NomadText(text, spec: NomadTypeTokens.bodyM, color: c.inkSecondary, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

/// The way to add one more, as wide as the cards above it.
class CareAddButton extends StatelessWidget {
  const CareAddButton({super.key, required this.label, required this.tone, required this.onTap, this.icon = Icons.add});

  final String label;
  final CareTone tone;
  final VoidCallback onTap;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final color = tone.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(NomadRadiusTokens.card),
          child: Container(
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(NomadRadiusTokens.card),
              border: Border.all(color: color.withValues(alpha: 0.55), width: 1.5),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 20, color: color),
                const SizedBox(width: 8),
                Flexible(
                  child: NomadText(label, spec: NomadTypeTokens.titleM, color: color),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
