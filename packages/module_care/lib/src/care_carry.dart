import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'data/care_models.dart';
import 'data/care_store.dart';
import 'ui/care_home_parts.dart' show CareTone;
import 'ui/doctor_card.dart';

/// What Care puts in the Kit, readable offline like a ticket:
/// - a medicine (`care:<medicine id>`), packed for the trip;
/// - the doctor card (`care:card@<user id>`), one tap from anywhere;
/// - an emergency contact (`care:contact@<contact id>`).
/// All are "always packed": relevant the whole time you travel.
class CareCarry implements CarryProvider {
  CareCarry(this.store, {this.session});

  final CareStore store;

  /// For the name on the doctor card (null: no name).
  final ValueListenable<NomadSession?>? session;

  static CarryRef refFor(Medication m) => CarryRef('care', m.id);
  static CarryRef cardRef(String userId) => CarryRef('care', 'card@$userId');
  static CarryRef contactRef(CareContact c) => CarryRef('care', 'contact@${c.id}');

  static String _short(String s) => s.length <= 24 ? s : '${s.substring(0, 23)}…';

  CarryItem? _item(CarryRef ref) {
    final id = ref.localId;
    if (id.startsWith('card@')) {
      final r = store.recordFor(id.substring(5));
      return CarryItem(
        ref: ref,
        title: 'Doctor card',
        tokenLabel: 'Doctor card',
        referenceCode: [
          r.basics.bloodType ?? 'Blood type not added',
          if (r.allergies.isNotEmpty) '${r.allergies.length} ${r.allergies.length == 1 ? 'allergy' : 'allergies'}',
        ].join(' · '),
        section: CarrySection.always,
      );
    }
    if (id.startsWith('contact@')) {
      final c = store.contactById(id.substring(8));
      if (c == null) return null;
      return CarryItem(
        ref: ref,
        title: [c.name, ?c.relation].join(' · '),
        tokenLabel: _short(c.name),
        referenceCode: c.phone,
        section: CarrySection.always,
      );
    }
    final m = store.medicationById(id);
    if (m == null) return null;
    return CarryItem(
      ref: ref,
      title: m.line,
      tokenLabel: _short(m.name),
      referenceCode: m.ingredient ?? m.schedule ?? 'Medicine',
      section: CarrySection.always,
    );
  }

  @override
  Future<CarryItem?> resolve(CarryRef ref) async => _item(ref);

  /// The doctor card opens as the card itself; the rest open Care.
  @override
  void show(BuildContext context, CarryRef ref) {
    final id = ref.localId;
    if (id.startsWith('card@')) {
      final userId = id.substring(5);
      final s = session?.value;
      unawaited(
        Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => DoctorCard(
              record: store.recordFor(userId),
              name: s == null || s.offline || s.userId != userId ? null : s.displayName,
              translation: store.translationsFor(userId).firstOrNull,
            ),
          ),
        ),
      );
      return;
    }
    ShellHost.maybeOf(context)?.goToTab('care');
  }

  @override
  Stream<CarryItem?> watch(CarryRef ref) {
    late final StreamController<CarryItem?> out;
    void emit() => out.add(_item(ref));
    out = StreamController<CarryItem?>(
      onListen: () {
        emit();
        store.addListener(emit);
      },
      onCancel: () => store.removeListener(emit),
    );
    return out.stream;
  }
}

/// "Carry in kit" for one of Care's things: the luggage tag flies from here
/// to the Kit, and the chip becomes "In your kit" (tap again to take it out).
/// Without the shell (tests, previews) it takes no room.
class CarryChip extends StatelessWidget {
  const CarryChip({super.key, required this.ref, this.tone = CareTone.tea, this.what});

  final CarryRef ref;
  final CareTone tone;

  /// For screen readers: "Doliprane".
  final String? what;

  @override
  Widget build(BuildContext context) {
    final host = ShellHost.maybeOf(context);
    if (host == null) return const SizedBox.shrink();
    final c = context.nomadColors;
    final color = tone.of(context);
    return ListenableBuilder(
      listenable: host.kit,
      builder: (context, _) {
        final packed = host.isCarried(ref);
        return Semantics(
          button: true,
          label: [packed ? 'In your kit. Take it out' : 'Carry in kit', ?what].join(': '),
          excludeSemantics: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () {
              if (packed) {
                host.uncarry(ref);
              } else {
                NomadHaptics.carry();
                host.carry(ref, from: context);
              }
            },
            child: AnimatedContainer(
              duration: NomadMotion.of(context).reduced ? Duration.zero : NomadMotionTokens.driftShort,
              constraints: const BoxConstraints(minHeight: 34),
              padding: const EdgeInsets.fromLTRB(9, 0, 12, 0),
              decoration: BoxDecoration(
                color: packed ? color.withValues(alpha: 0.18) : null,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: packed ? color.withValues(alpha: 0.6) : c.lineStrong.withValues(alpha: 0.6)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    packed ? Icons.luggage : Icons.luggage_outlined,
                    size: 16,
                    color: packed ? color : c.inkSecondary,
                  ),
                  const SizedBox(width: 6),
                  NomadText(
                    packed ? 'In your kit' : 'Carry in kit',
                    spec: NomadTypeTokens.labelM,
                    color: packed ? color : c.inkSecondary,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
