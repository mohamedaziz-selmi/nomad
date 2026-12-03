import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../data/card_translation.dart';
import '../data/care_models.dart';

/// The medical card for a doctor or pharmacist abroad: light, large type,
/// nothing but the facts. (The SOS screen has its own responder card.)
///
/// With a [translation] it is a card with two sides: English on the front,
/// the local language on the back. Tap it (or the language button) to turn it
/// over: the doctor reads one side, the person checks the other.
class DoctorCard extends StatefulWidget {
  const DoctorCard({super.key, required this.record, this.name, this.translation});

  final CareRecord record;
  final String? name;
  final CardTranslation? translation;

  @override
  State<DoctorCard> createState() => _DoctorCardState();
}

/// "Hand over": Android's app pinning keeps a stranger on this card.
class _DoctorCardState extends State<DoctorCard> {
  static const _device = MethodChannel('nomad/device');
  bool _pinned = false;
  bool _back = false;

  Future<void> _pin(bool on) async {
    var ok = false;
    try {
      ok = await _device.invokeMethod<bool>('pin', {'on': on}) ?? false;
    } on Exception {
      ok = false;
    }
    if (mounted) setState(() => _pinned = on && ok);
  }

  void _turn() {
    if (widget.translation == null) return;
    NomadHaptics.turn();
    setState(() => _back = !_back);
  }

  @override
  void dispose() {
    if (_pinned) unawaited(_device.invokeMethod<bool>('pin', {'on': false}));
    super.dispose();
  }

  /// One side: every entry in English, or every entry in [t]'s language.
  Widget _side(CardTranslation? t) {
    const c = NomadColors.light;
    final r = widget.record;
    final lang = t?.language;
    Widget block(String label, List<Widget> lines) => Padding(
      padding: const EdgeInsets.only(top: 22),
      child: MergeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NomadText(label, spec: NomadTypeTokens.labelKicker, color: c.inkSecondary),
            const SizedBox(height: 6),
            ...lines,
          ],
        ),
      ),
    );
    Widget line(String text, {bool strong = false}) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: NomadText(
        t?.of(text) ?? text,
        spec: (strong ? NomadTypeTokens.titleL : NomadTypeTokens.bodyM).withSize(strong ? 24 : 19),
        color: c.inkPrimary,
      ),
    );
    String label(String english, String Function(CardLanguage) local) => lang == null ? english : local(lang);
    final none = lang?.none ?? 'None known';
    final contact = r.primaryContact;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      decoration: BoxDecoration(
        color: c.surfaceRaised,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: c.lineHairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NomadText(
            lang == null ? 'ENGLISH' : lang.native.toUpperCase(),
            spec: NomadTypeTokens.labelKicker,
            color: c.inkTertiary,
          ),
          const SizedBox(height: 6),
          Semantics(
            header: true,
            child: NomadText(lang?.title ?? 'Medical card', spec: NomadTypeTokens.displayM, color: c.inkPrimary),
          ),
          if (widget.name case final n?) NomadText(n, spec: NomadTypeTokens.titleL.withSize(22), color: c.inkSecondary),
          if (r.basics.bloodType case final b?) block(label('Blood type', (l) => l.blood), [line(b, strong: true)]),
          block(label('Allergies', (l) => l.allergies), [
            if (r.allergies.isEmpty) line(none),
            for (final a in r.allergies) line(a.line, strong: a.severity == Severity.severe),
          ]),
          block(label('Conditions', (l) => l.conditions), [
            if (r.conditions.isEmpty) line(none),
            for (final x in r.conditions) line(x.name),
          ]),
          if (r.medications.isNotEmpty)
            block(label('Medicines', (l) => l.medicines), [for (final m in r.medications) line(m.line)]),
          if (r.basics.notes case final n?) block(label('Note', (l) => l.note), [line(n)]),
          if (contact != null)
            block(label('Emergency contact', (l) => l.contact), [
              line([contact.name, ?contact.relation].join(' · ')),
              // A phone number reads the same everywhere.
              NomadText(contact.phone, spec: NomadTypeTokens.titleL.withSize(24), color: c.inkPrimary),
            ]),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const c = NomadColors.light;
    final t = widget.translation;
    final front = _side(null);
    final Widget card;
    if (t == null) {
      card = front;
    } else if (MediaQuery.disableAnimationsOf(context)) {
      // Reduced motion: the other side fades in, no turning.
      card = AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        child: KeyedSubtree(key: ValueKey(_back), child: _back ? _side(t) : front),
      );
    } else {
      final back = _side(t);
      card = TweenAnimationBuilder<double>(
        tween: Tween(end: _back ? 1 : 0),
        duration: const Duration(milliseconds: 560),
        curve: Curves.easeInOutCubic,
        builder: (context, v, _) {
          // Past halfway the back shows, itself turned so it reads the right way.
          final backShowing = v >= 0.5;
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.0011)
              ..rotateY(v * math.pi),
            child: backShowing
                ? Transform(alignment: Alignment.center, transform: Matrix4.rotationY(math.pi), child: back)
                : front,
          );
        },
      );
    }
    return Theme(
      data: NomadTheme.light(),
      child: Scaffold(
        backgroundColor: c.surfaceCard,
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 40),
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  NomadButton.secondary(label: 'Close', onPressed: () => Navigator.of(context).maybePop()),
                  if (!_pinned) NomadButton.secondary(label: 'Hand over', onPressed: () => unawaited(_pin(true))),
                  if (t != null)
                    NomadButton(
                      label: _back ? 'English' : t.language.native,
                      semanticLabel: _back
                          ? 'Turn the card over: English'
                          : 'Turn the card over: ${t.language.english}',
                      onPressed: _turn,
                    ),
                ],
              ),
              if (_pinned)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: NomadText(
                    'If Android asks, tap "Got it": the phone then stays on this card and nothing else can be opened. To leave: swipe up and hold (or hold Back and Overview together).',
                    spec: NomadTypeTokens.bodyS,
                    color: c.inkSecondary,
                  ),
                ),
              const SizedBox(height: 16),
              GestureDetector(onTap: _turn, child: card),
              if (t != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: NomadText(
                    'Tap the card to turn it over: English on one side, ${t.language.native} on the other.',
                    spec: NomadTypeTokens.bodyS,
                    color: c.inkSecondary,
                    textAlign: TextAlign.center,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
