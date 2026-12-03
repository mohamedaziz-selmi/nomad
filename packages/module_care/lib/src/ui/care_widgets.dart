import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../data/care_models.dart';

abstract final class CareFormat {
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// "30 Oct 2026"
  static String date(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

  /// "today", "yesterday", "12 days ago", "30 Oct 2026" (after two months).
  static String since(DateTime d, DateTime now) {
    final days = DateTime(now.year, now.month, now.day).difference(DateTime(d.year, d.month, d.day)).inDays;
    return switch (days) {
      <= 0 => 'today',
      1 => 'yesterday',
      < 60 => '$days days ago',
      _ => date(d),
    };
  }

  static String count(int n, String one, [String? many]) => '$n ${n == 1 ? one : many ?? '${one}s'}';
}

/// Done: a filled check. To do: an empty ring. Never colour alone.
class StatusMark extends StatelessWidget {
  const StatusMark({super.key, required this.done});

  final bool done;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: done ? c.accentMeadow : null,
        border: done ? null : Border.all(color: c.lineStrong, width: 1.5),
      ),
      child: done ? NomadIcon(NomadGlyphs.check, size: 16, color: c.actionPrimaryFg, strokeWidth: 2.4) : null,
    );
  }
}

/// "Ready for an emergency": the three things the SOS screen can show, each
/// with what's there or what to do next.
class ReadinessCard extends StatelessWidget {
  const ReadinessCard({
    super.key,
    required this.record,
    required this.now,
    required this.onCard,
    required this.onContact,
    required this.onPlan,
  });

  final CareRecord record;
  final DateTime now;
  final VoidCallback onCard;
  final VoidCallback onContact;
  final VoidCallback onPlan;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final r = record;
    final ready = r.readiness;
    final plan = r.emergencyPlan;
    final draft = r.plans.where((p) => !p.reviewed).firstOrNull;
    final contact = r.primaryContact;

    final cardSummary = [
      ?r.basics.bloodType,
      if (r.allergies.isNotEmpty) CareFormat.count(r.allergies.length, 'allergy', 'allergies'),
      if (r.conditions.isNotEmpty) CareFormat.count(r.conditions.length, 'condition'),
      if (r.medications.isNotEmpty) CareFormat.count(r.medications.length, 'medicine'),
    ].join(' · ');

    return NomadCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: NomadText(
                  ready == 3 ? 'Ready for an emergency' : 'Get ready for an emergency',
                  spec: NomadTypeTokens.titleL,
                ),
              ),
              NomadText('$ready of 3', spec: NomadTypeTokens.monoM, color: c.inkSecondary),
            ],
          ),
          const SizedBox(height: 10),
          ExcludeSemantics(
            child: Row(
              children: [
                for (var i = 0; i < 3; i++) ...[
                  if (i > 0) const SizedBox(width: 4),
                  Expanded(
                    child: Container(
                      height: 4,
                      decoration: BoxDecoration(
                        color: i < ready ? c.accentMeadow : c.lineHairline,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 6),
          _Step(
            done: r.hasMedicalCard,
            title: 'Medical card',
            detail: r.hasMedicalCard ? cardSummary : 'Blood type, allergies, conditions, medicines',
            onTap: onCard,
          ),
          _Step(
            done: contact != null,
            title: 'Emergency contact',
            detail: contact == null ? 'Who should the SOS screen call?' : '${contact.name} · ${contact.phone}',
            onTap: onContact,
          ),
          _Step(
            done: plan != null,
            title: 'Care plan',
            detail: plan != null
                ? '${plan.title} · reviewed ${CareFormat.since(plan.reviewedAt!, now)}'
                : draft != null
                ? 'Review "${draft.title}" so it shows in an emergency'
                : 'What to do if something happens',
            onTap: onPlan,
          ),
          const SizedBox(height: 4),
          NomadText(
            'This is what the red SOS key shows. It never leaves this phone.',
            spec: NomadTypeTokens.bodyS,
            color: c.inkTertiary,
          ),
          const SizedBox(height: 6),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.done, required this.title, required this.detail, required this.onTap});

  final bool done;
  final String title;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return MergeSemantics(
      child: Semantics(
        button: true,
        value: done ? 'Done' : 'To do',
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(NomadRadiusTokens.input),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    StatusMark(done: done),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          NomadText(title, spec: NomadTypeTokens.titleM),
                          const SizedBox(height: 2),
                          NomadText(detail, spec: NomadTypeTokens.bodyS, color: done ? c.inkSecondary : c.inkTertiary),
                        ],
                      ),
                    ),
                    Transform.flip(flipX: true, child: NomadIcon(NomadGlyphs.back, size: 18, color: c.inkTertiary)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Small round icon button (remove, move) with a 48 dp hit area.
class IconAction extends StatelessWidget {
  const IconAction({super.key, required this.glyph, required this.label, required this.onPressed, this.turns = 0});

  final NomadGlyph glyph;
  final String label;
  final VoidCallback? onPressed;

  /// Quarter turns (the back chevron doubles as up / down).
  final int turns;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: SizedBox.square(
          dimension: 44,
          child: Center(
            child: RotatedBox(
              quarterTurns: turns,
              child: NomadIcon(glyph, size: 18, color: onPressed == null ? c.lineStrong : c.inkSecondary),
            ),
          ),
        ),
      ),
    );
  }
}
