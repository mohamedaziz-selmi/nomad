import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../data/care_models.dart';
import 'care_home_parts.dart' show CareTone;
import 'care_motion.dart';

/// One first-aid guide: short steps, one at a time, for someone who is scared.
///
/// The steps follow the common ground of public first-aid guidance (Red
/// Cross / Red Crescent, European Resuscitation Council, NHS) for adults. They
/// are a reminder for the minutes before help arrives, not training and not
/// medical advice; every guide starts with calling the emergency number.
@immutable
class FirstAidGuide {
  const FirstAidGuide(this.id, this.title, this.when, this.steps, {this.beat = false});

  final String id;
  final String title;

  /// "Not breathing, not responding".
  final String when;
  final List<String> steps;

  /// Offers the compression beat (CPR).
  final bool beat;

  static const all = [
    FirstAidGuide('cpr', 'CPR', 'Not responding, and not breathing normally', [
      'Call the emergency number now, or have someone call. Put the phone on speaker.',
      'Lay them on their back on a firm surface. Kneel beside their chest.',
      'Put the heel of one hand on the centre of the chest, the other hand on top. Lock your elbows.',
      'Push hard and fast: about 5 centimetres deep, 100 to 120 times a minute. Let the chest rise each time. Start the beat below and follow it.',
      'If you are trained: after every 30 pushes give 2 rescue breaths. If not, keep pushing without stopping.',
      'If there is a defibrillator nearby, send someone for it and follow its voice. Do not stop until help takes over or they breathe normally.',
    ], beat: true),
    FirstAidGuide('choking', 'Choking', 'Cannot breathe, cough or speak', [
      'If they can cough, tell them to keep coughing. Do not hit their back yet.',
      'If they cannot: stand behind and to the side, lean them forward, and give up to 5 sharp blows between the shoulder blades with the heel of your hand.',
      'Still blocked: stand behind them, put a fist just above the navel, hold it with your other hand, and pull sharply inwards and upwards. Up to 5 times.',
      'Keep alternating 5 back blows and 5 thrusts. Have someone call the emergency number.',
      'If they stop responding: lay them down, call the emergency number, and start CPR.',
    ]),
    FirstAidGuide('bleeding', 'Heavy bleeding', 'Blood that does not stop', [
      'Call the emergency number, or have someone call.',
      'Press firmly on the wound with a clean cloth, or your hand if there is nothing else.',
      'Keep pressing without lifting. If blood comes through, add another cloth on top: do not remove the first.',
      'Lay them down and keep them warm. Keep pressing until help arrives.',
    ]),
    FirstAidGuide('burn', 'Burns', 'Heat, hot liquid, chemicals or sun', [
      'Cool the burn under cool running water for 20 minutes. Not ice, not iced water.',
      'Take off rings, watches and clothing near the burn, unless they are stuck to the skin.',
      'Cover it loosely with cling film or a clean, dry cloth. No creams, butter or toothpaste.',
      'Call the emergency number for a burn larger than their hand, deep or white, on the face, hands or joints, or from chemicals or electricity.',
    ]),
    FirstAidGuide('allergy', 'Severe allergic reaction', 'Swollen lips or throat, trouble breathing, faint', [
      'Call the emergency number now and say "anaphylaxis".',
      'If they carry an adrenaline auto-injector, use it now: press it into the outer thigh, through clothing if needed, and hold as its label says.',
      'Lay them down with their legs raised. If breathing is hard, let them sit up instead. Do not let them stand or walk.',
      'No better after 5 minutes and there is a second injector: use it.',
      'If they stop responding and do not breathe normally: start CPR.',
    ]),
    FirstAidGuide('unconscious', 'Unresponsive but breathing', 'Fainted and not waking, but breathing', [
      'Check they are breathing normally: look at the chest, listen, for up to 10 seconds.',
      'Call the emergency number.',
      'Roll them onto their side, top knee bent, head tilted back a little so the airway stays open.',
      'Stay with them and keep checking their breathing. If it stops, start CPR.',
    ]),
  ];

  static FirstAidGuide? byId(String? id) => all.where((g) => g.id == id).firstOrNull;
}

/// How a guide looks: its colour, its sign, and how fast the sign moves
/// (CPR's heart beats at the compression rate; a flame flickers; the rest breathe).
({CareTone tone, IconData icon, Duration pulse}) firstAidLook(String id) => switch (id) {
  'cpr' => (tone: CareTone.fire, icon: Icons.favorite, pulse: const Duration(milliseconds: 545)),
  'choking' => (tone: CareTone.air, icon: Icons.air, pulse: const Duration(milliseconds: 1400)),
  'bleeding' => (tone: CareTone.fire, icon: Icons.water_drop, pulse: const Duration(milliseconds: 1100)),
  'burn' => (tone: CareTone.air, icon: Icons.local_fire_department, pulse: const Duration(milliseconds: 700)),
  'allergy' => (tone: CareTone.spirit, icon: Icons.coronavirus_outlined, pulse: const Duration(milliseconds: 1600)),
  _ => (tone: CareTone.water, icon: Icons.airline_seat_flat, pulse: const Duration(milliseconds: 2400)),
};

/// A sign that moves like what it stands for: grows and settles once every
/// [period]. Reduced motion: still.
class PulsingSign extends StatefulWidget {
  const PulsingSign({super.key, required this.icon, required this.color, required this.period, this.size = 56});

  final IconData icon;
  final Color color;
  final Duration period;
  final double size;

  @override
  State<PulsingSign> createState() => _PulsingSignState();
}

class _PulsingSignState extends State<PulsingSign> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.period);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (NomadMotion.of(context).reduced) {
      _c.stop();
    } else if (!_c.isAnimating) {
      unawaited(_c.repeat());
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return SizedBox.square(
      dimension: s,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, icon) {
          // A quick swell, a slow settle: a beat, not a sine wave.
          final t = _c.value;
          final swell = t < 0.25 ? Curves.easeOut.transform(t / 0.25) : 1 - Curves.easeIn.transform((t - 0.25) / 0.75);
          return Stack(
            alignment: Alignment.center,
            children: [
              // The ring it sends out.
              Opacity(
                opacity: (1 - t) * 0.35,
                child: Container(
                  width: s * (0.62 + 0.38 * t),
                  height: s * (0.62 + 0.38 * t),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: widget.color, width: 1.5),
                  ),
                ),
              ),
              Container(
                width: s * 0.72,
                height: s * 0.72,
                decoration: BoxDecoration(shape: BoxShape.circle, color: widget.color.withValues(alpha: 0.16)),
              ),
              Transform.scale(scale: 1 + 0.14 * swell, child: icon),
            ],
          );
        },
        child: Icon(widget.icon, size: s * 0.42, color: widget.color),
      ),
    );
  }
}

/// The guides, found by what you see ("Not breathing, not responding"), not
/// by their medical name. Open to anyone holding the phone: never behind the
/// medical lock.
class FirstAidScreen extends StatelessWidget {
  const FirstAidScreen({super.key, this.card, this.speak});

  /// For the person's own details in a guide (their severe allergies).
  final CareRecord? card;

  /// Reads a step in Iroh's voice (null: silent).
  final void Function(String line)? speak;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    final host = ShellHost.maybeOf(context);
    final number = host?.whereabouts.emergencyNumber;
    return DockKit(
      child: Material(
        color: c.surfaceGround,
        child: CustomScrollView(
          slivers: [
            NomadSliverAppBar(
              kicker: 'Care · until help arrives',
              title: 'What do you see?',
              backLabel: 'Care',
              onBack: () => Navigator.of(context).maybePop(),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(m, 4, m, 40 + MediaQuery.paddingOf(context).bottom),
              sliver: SliverList.list(
                children: [
                  if (host != null)
                    Arrive(
                      index: 0,
                      child: _CallFirst(number: number, onTap: host.openEmergency),
                    ),
                  const SizedBox(height: 14),
                  for (final (i, g) in FirstAidGuide.all.indexed)
                    Arrive(
                      index: i + 1,
                      child: _GuideCard(
                        guide: g,
                        onTap: () => unawaited(
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => FirstAidGuidePage(guide: g, card: card, speak: speak),
                            ),
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                  NomadText(
                    'Short steps for the minutes before help arrives. A reminder, not training.',
                    spec: NomadTypeTokens.bodyS,
                    color: c.inkTertiary,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Call 190 first": the one thing every guide starts with, always on top.
class _CallFirst extends StatelessWidget {
  const _CallFirst({required this.number, required this.onTap});

  final String? number;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Semantics(
      button: true,
      child: Material(
        color: c.signalSos,
        borderRadius: BorderRadius.circular(NomadRadiusTokens.card),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
            child: Row(
              children: [
                const Icon(Icons.call, color: Color(0xFFFFFFFF)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NomadText(
                        number == null ? 'Call for help first' : 'Call $number first',
                        spec: NomadTypeTokens.titleL,
                        color: const Color(0xFFFFFFFF),
                      ),
                      const NomadText(
                        'Opens SOS. Put the phone on speaker, then follow a guide.',
                        spec: NomadTypeTokens.bodyS,
                        color: Color(0xE6FFFFFF),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: Color(0xFFFFFFFF)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One guide: the sign you would see, large; its name small; its own colour
/// and a sign that moves.
class _GuideCard extends StatelessWidget {
  const _GuideCard({required this.guide, required this.onTap});

  final FirstAidGuide guide;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final look = firstAidLook(guide.id);
    final tone = look.tone.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        button: true,
        label: '${guide.title}. ${guide.when}. ${guide.steps.length} steps',
        excludeSemantics: true,
        child: Material(
          color: Color.alphaBlend(tone.withValues(alpha: 0.07), c.surfaceCard),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(NomadRadiusTokens.card),
            side: BorderSide(color: tone.withValues(alpha: 0.4)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            splashColor: tone.withValues(alpha: 0.14),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
              child: Row(
                children: [
                  PulsingSign(icon: look.icon, color: tone, period: look.pulse, size: 64),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        NomadText(guide.title, spec: NomadTypeTokens.labelKicker, color: tone),
                        const SizedBox(height: 2),
                        NomadText(guide.when, spec: NomadTypeTokens.titleL),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            // The steps as a path: you see how long it is before you start.
                            for (var i = 0; i < guide.steps.length; i++)
                              Container(
                                width: 14,
                                height: 4,
                                margin: const EdgeInsets.only(right: 3),
                                decoration: BoxDecoration(
                                  color: tone.withValues(alpha: 0.55),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            const SizedBox(width: 6),
                            NomadText(
                              '${guide.steps.length} steps${guide.beat ? ' · with the beat' : ''}',
                              spec: NomadTypeTokens.bodyS,
                              color: c.inkSecondary,
                            ),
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
      ),
    );
  }
}

/// One guide, a step at a time in large type, read aloud; CPR adds the beat.
/// Swipe, or use the buttons; the bar on top shows how far along you are.
class FirstAidGuidePage extends StatefulWidget {
  const FirstAidGuidePage({super.key, required this.guide, this.card, this.speak});

  final FirstAidGuide guide;
  final CareRecord? card;
  final void Function(String line)? speak;

  @override
  State<FirstAidGuidePage> createState() => _FirstAidGuidePageState();
}

class _FirstAidGuidePageState extends State<FirstAidGuidePage> {
  int _i = 0;

  /// Which way the next step comes in from.
  bool _forward = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _say());
  }

  void _say() => widget.speak?.call(widget.guide.steps[_i]);

  @override
  void dispose() {
    // Leaving the page: he stops mid-sentence (an empty line is silence).
    widget.speak?.call('');
    super.dispose();
  }

  void _go(int to) {
    final next = to.clamp(0, widget.guide.steps.length - 1);
    if (next == _i) return;
    setState(() {
      _forward = next > _i;
      _i = next;
    });
    NomadHaptics.ticked();
    _say();
  }

  /// Their own card, where it matters: the allergies a helper should know.
  String? get _own {
    if (widget.guide.id != 'allergy') return null;
    final severe = [
      for (final a in widget.card?.allergies ?? const <HealthItem>[])
        if (a.severity == Severity.severe) a.name,
    ];
    final injector = (widget.card?.medications ?? const <Medication>[])
        .where(
          (m) => RegExp(
            r'epipen|adrenalin|epinephrin|jext|anapen',
            caseSensitive: false,
          ).hasMatch('${m.name} ${m.ingredient}'),
        )
        .firstOrNull;
    if (severe.isEmpty && injector == null) return null;
    return [
      if (severe.isNotEmpty) 'On this medical card: severe allergy to ${severe.join(', ')}.',
      if (injector != null) 'It lists ${injector.name}: look for it in their bag.',
    ].join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    final g = widget.guide;
    final look = firstAidLook(g.id);
    final tone = look.tone.of(context);
    final host = ShellHost.maybeOf(context);
    final number = host?.whereabouts.emergencyNumber;
    final last = _i == g.steps.length - 1;
    final reduced = NomadMotion.of(context).reduced;
    return Scaffold(
      backgroundColor: c.surfaceGround,
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.fromLTRB(m, 8, m, 32),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: NomadButton.ghost(
                label: 'First aid',
                icon: NomadGlyphs.back,
                compact: true,
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                PulsingSign(icon: look.icon, color: tone, period: look.pulse, size: 44),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NomadText(g.title, spec: NomadTypeTokens.labelKicker, color: tone),
                      NomadText(
                        'Step ${_i + 1} of ${g.steps.length}',
                        spec: NomadTypeTokens.bodyS,
                        color: c.inkSecondary,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // How far along: one segment a step; tap one to jump to it.
            Row(
              children: [
                for (var i = 0; i < g.steps.length; i++)
                  Expanded(
                    child: Semantics(
                      button: true,
                      label: 'Go to step ${i + 1}',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _go(i),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 12),
                          child: AnimatedContainer(
                            duration: reduced ? Duration.zero : NomadMotionTokens.driftShort,
                            curve: NomadMotionTokens.driftCurve,
                            height: i == _i ? 8 : 5,
                            decoration: BoxDecoration(
                              color: i <= _i ? tone : c.lineStrong.withValues(alpha: 0.35),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragEnd: (d) {
                final v = d.primaryVelocity ?? 0;
                if (v < -200) _go(_i + 1);
                if (v > 200) _go(_i - 1);
              },
              child: AnimatedSwitcher(
                duration: reduced ? Duration.zero : NomadMotionTokens.driftShort,
                switchInCurve: NomadMotionTokens.driftCurve,
                switchOutCurve: Curves.easeIn,
                layoutBuilder: (current, previous) =>
                    Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
                transitionBuilder: (child, animation) {
                  // The new step slides in from where you are heading; the old one fades.
                  final coming = child.key == ValueKey(_i);
                  final from = Offset(coming ? (_forward ? 0.12 : -0.12) : 0, 0);
                  return FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween(begin: from, end: Offset.zero).animate(animation),
                      child: child,
                    ),
                  );
                },
                child: _StepCard(key: ValueKey(_i), number: _i + 1, text: g.steps[_i], tone: tone),
              ),
            ),
            if (_own case final own?) ...[const SizedBox(height: 14), NomadNotice(own, problem: true)],
            if (g.beat) ...[const SizedBox(height: 16), const CompressionBeat()],
            const SizedBox(height: 20),
            Row(
              children: [
                if (_i > 0) ...[
                  Expanded(
                    child: NomadButton.secondary(label: 'Back', expand: true, onPressed: () => _go(_i - 1)),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  flex: 2,
                  child: NomadButton(
                    label: last ? 'Start again' : 'Next step',
                    expand: true,
                    onPressed: () => _go(last ? 0 : _i + 1),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (host != null)
              NomadButton(
                label: number == null ? 'Open SOS to call for help' : 'Open SOS to call $number',
                variant: NomadButtonVariant.destructive,
                expand: true,
                onPressed: host.openEmergency,
              ),
            const SizedBox(height: 14),
            NomadText(
              'General first-aid guidance for adults (Red Cross, ERC, NHS). Not a substitute for training or for the emergency services.',
              spec: NomadTypeTokens.bodyS,
              color: c.inkTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

/// One step: its number large and faint behind, the words in front.
class _StepCard extends StatelessWidget {
  const _StepCard({super.key, required this.number, required this.text, required this.tone});

  final int number;
  final String text;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 190),
      decoration: BoxDecoration(
        color: Color.alphaBlend(tone.withValues(alpha: 0.07), c.surfaceCard),
        borderRadius: BorderRadius.circular(NomadRadiusTokens.card),
        border: Border.all(color: tone.withValues(alpha: 0.4)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned(
            right: 6,
            bottom: -34,
            child: ExcludeSemantics(
              child: NomadText(
                '$number',
                spec: NomadTypeTokens.displayM.withSize(170),
                color: tone.withValues(alpha: 0.13),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 22),
            child: Semantics(liveRegion: true, child: NomadText(text, spec: NomadTypeTokens.titleL.withSize(24))),
          ),
        ],
      ),
    );
  }
}

/// The CPR beat: 110 compressions a minute, as a click, a vibration and a
/// pulse on screen, counted 1 to 30 (then again). Reduced motion: the count
/// and the click, no pulsing.
class CompressionBeat extends StatefulWidget {
  const CompressionBeat({super.key, this.perMinute = 110});

  final int perMinute;

  @override
  State<CompressionBeat> createState() => _CompressionBeatState();
}

class _CompressionBeatState extends State<CompressionBeat> {
  Timer? _timer;
  int _count = 0;
  bool _down = false;

  bool get _running => _timer != null;

  void _toggle() {
    if (_running) {
      _timer?.cancel();
      setState(() {
        _timer = null;
        _count = 0;
        _down = false;
      });
      return;
    }
    final beat = Duration(microseconds: 60000000 ~/ widget.perMinute);
    void push() {
      NomadHaptics.ticked();
      unawaited(SystemSound.play(SystemSoundType.click));
      setState(() {
        _count = _count % 30 + 1;
        _down = true;
      });
      Timer(beat ~/ 2, () {
        if (mounted && _running) setState(() => _down = false);
      });
    }

    setState(() => _timer = Timer.periodic(beat, (_) => push()));
    push();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final reduced = NomadMotion.of(context).reduced;
    return NomadCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 84,
            child: Center(
              child: AnimatedContainer(
                duration: Duration(milliseconds: reduced ? 0 : 110),
                width: _running && _down && !reduced ? 62 : 84,
                height: _running && _down && !reduced ? 62 : 84,
                decoration: BoxDecoration(shape: BoxShape.circle, color: _running ? c.signalSos : c.surfaceSunken),
                alignment: Alignment.center,
                child: Semantics(
                  liveRegion: false,
                  child: NomadText(
                    _running ? '$_count' : '110',
                    spec: NomadTypeTokens.displayS,
                    color: _running ? const Color(0xFFFFFFFF) : c.inkSecondary,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                NomadText(
                  _running ? 'Push on every beat' : 'The beat: ${widget.perMinute} a minute',
                  spec: NomadTypeTokens.titleM,
                ),
                NomadText(
                  _running ? 'Counts to 30, then again. Keep going.' : 'A click and a vibration for each push.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkSecondary,
                ),
                const SizedBox(height: 8),
                NomadButton.secondary(
                  label: _running ? 'Stop the beat' : 'Start the beat',
                  compact: true,
                  onPressed: _toggle,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
