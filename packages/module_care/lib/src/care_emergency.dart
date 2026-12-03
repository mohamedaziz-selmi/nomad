import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'data/card_translation.dart';
import 'data/care_models.dart';
import 'data/care_store.dart';

/// What the SOS screen shows from Care, for whoever is signed in: the primary
/// contact, the medical card and the chosen plan once reviewed.
///
/// Synchronous reads from [CareStore]'s memory (handoff §9.1: < 50 ms, no
/// disk, no network). Signed out → nothing personal is shown. Only what the
/// person entered is ever shown: no mock data, not even in demo builds (a
/// stranger's allergies on your SOS screen would be dangerous).
class CareEmergencyInfo extends EmergencyInfoProvider {
  CareEmergencyInfo({required this.store, required this.session, this.country});

  final CareStore store;
  final ValueListenable<NomadSession?> session;

  /// Where the phone's network is now (ISO alpha-2), read once in a while.
  final String? Function()? country;

  /// The card in the local language if prepared, else the one prepared last.
  CardTranslation? _translation(String userId) {
    final here = CardLanguage.forCountry(country?.call());
    final mine = store.translationsFor(userId).where((t) => t.lang != 'en').toList();
    return mine.where((t) => t.lang == here?.code).firstOrNull ?? mine.firstOrNull;
  }

  CareRecord? get _record {
    final s = session.value;
    return s == null ? null : store.recordFor(s.userId);
  }

  @override
  EmergencyContact? emergencyContact() {
    final c = _record?.primaryContact;
    if (c == null) return null;
    return EmergencyContact(
      name: c.relation == null ? c.name : '${c.name} (${c.relation!.toLowerCase()})',
      phone: c.phone.replaceAll(RegExp(r'[^0-9+]'), ''),
      displayPhone: c.phone,
    );
  }

  @override
  MedicalCard? medicalCard() {
    final r = _record;
    if (r == null || (!r.hasMedicalCard && r.basics.notes == null)) return null;
    return MedicalCard(
      holderName: session.value?.offline == true ? null : session.value?.displayName,
      allergies: [for (final a in r.allergies) a.line],
      conditions: [for (final c in r.conditions) c.name],
      medications: [for (final m in r.medications) m.line],
      bloodType: r.basics.bloodType,
      notes: r.basics.notes,
      translation: switch (_translation(session.value!.userId)) {
        final t? => MedicalCardTranslation(
          language: t.language.native,
          title: t.language.title,
          labels: {
            'allergies': t.language.allergies,
            'conditions': t.language.conditions,
            'medicines': t.language.medicines,
            'blood': t.language.blood,
            'note': t.language.note,
          },
          allergies: [for (final a in r.allergies) t.of(a.line)],
          conditions: [for (final c in r.conditions) t.of(c.name)],
          medications: [for (final m in r.medications) t.of(m.line)],
          notes: r.basics.notes == null ? null : t.of(r.basics.notes!),
        ),
        null => null,
      },
    );
  }

  @override
  EmergencyPlan? emergencyPlan() {
    final p = _record?.emergencyPlan;
    if (p == null) return null;
    return EmergencyPlan(
      title: p.title,
      reviewedAt: p.reviewedAt,
      reader: (_) => PlanReader(title: p.title, situation: p.situation, steps: p.steps),
    );
  }
}

/// A plan, read in a hurry: dark, large, numbered, nothing else on screen.
/// Also used from Care to preview it.
class PlanReader extends StatelessWidget {
  const PlanReader({super.key, required this.title, required this.steps, this.situation});

  final String title;
  final String? situation;
  final List<String> steps;

  @override
  Widget build(BuildContext context) {
    const c = NomadColors.dark;
    return Theme(
      data: NomadTheme.dark(),
      child: Scaffold(
        backgroundColor: c.surfaceGround,
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: NomadButton.secondary(label: 'Close', onPressed: () => Navigator.of(context).maybePop()),
              ),
              const SizedBox(height: 16),
              Semantics(
                header: true,
                child: NomadText(title, spec: NomadTypeTokens.displayM, color: c.inkPrimary),
              ),
              if (situation != null) ...[
                const SizedBox(height: 8),
                NomadText(situation!, spec: NomadTypeTokens.bodyM.withSize(17), color: c.inkSecondary),
              ],
              const SizedBox(height: 24),
              for (final (i, step) in steps.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: MergeSemantics(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(shape: BoxShape.circle, color: c.accentMeadow),
                          child: NomadText('${i + 1}', spec: NomadTypeTokens.titleL, color: c.actionPrimaryFg),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: NomadText(step, spec: NomadTypeTokens.titleL.withSize(21), color: c.inkPrimary),
                          ),
                        ),
                      ],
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
