import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'iroh_art.dart';

// Pieces of Uncle Iroh shared by the conversation and the guided screens.

/// The picture for the moment: crossfades between moments, breathes at rest.
class IrohStage extends StatelessWidget {
  const IrohStage({
    super.key,
    required this.art,
    required this.height,
    required this.onBack,
    this.breath,
    this.backLabel = 'Care',
  });

  final IrohArt art;

  /// Idle breath (0 → 1, repeating); null: still.
  final Animation<double>? breath;
  final String backLabel;
  final double height;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final mq = MediaQuery.of(context);
    final motion = NomadMotion.of(context);
    final l = NomadLayout.of(context);
    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ExcludeSemantics(
            child: ColoredBox(
              color: c.surfaceSunken,
              child: AnimatedSwitcher(
                duration: motion.reduced ? motion.fade : const Duration(milliseconds: 600),
                child: AnimatedBuilder(
                  key: ValueKey(art),
                  animation: breath ?? kAlwaysCompleteAnimation,
                  builder: (context, child) => Transform.scale(
                    scale: 1 + 0.006 * Curves.easeInOutSine.transform(breath?.value ?? 0),
                    alignment: Alignment.bottomCenter,
                    child: child,
                  ),
                  child: IrohArtImage(art: art, cacheWidth: (mq.size.width * mq.devicePixelRatio).round()),
                ),
              ),
            ),
          ),
          // Status bar legibility over the art (the theme's scrim, fading out).
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 100,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [NomadColors.dark.scrim, NomadColors.dark.scrim.withValues(alpha: 0)],
                ),
              ),
            ),
          ),
          // The art yields into the ground.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: height * 0.3,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    c.surfaceGround.withValues(alpha: 0),
                    c.surfaceGround.withValues(alpha: 0.6),
                    c.surfaceGround,
                  ],
                  stops: const [0, 0.6, 1],
                ),
              ),
            ),
          ),
          Positioned(
            top: mq.padding.top + 4,
            left: l.screenMargin - 12,
            // Over any art, light or dark: a scrim pill (like the Journey hero's chips).
            child: Theme(
              data: NomadTheme.dark(),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: NomadColors.dark.surfaceGround.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: NomadButton.ghost(label: backLabel, icon: NomadGlyphs.back, compact: true, onPressed: onBack),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Cropped to fill, or (for [IrohArt.whole]) shown whole over its own
/// background colour, taken from the art's top-left corner.
class IrohArtImage extends StatelessWidget {
  const IrohArtImage({super.key, required this.art, required this.cacheWidth});

  final IrohArt art;
  final int cacheWidth;

  @override
  Widget build(BuildContext context) {
    final image = art.provider(cacheWidth: cacheWidth);
    if (!art.whole) {
      return Image(
        image: image,
        fit: BoxFit.cover,
        alignment: art.alignment,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        // The corner, magnified: a flat fill in the art's own colour.
        ClipRect(
          child: Transform.scale(
            scale: 60,
            alignment: Alignment.topLeft,
            child: Image(image: image, fit: BoxFit.cover, alignment: Alignment.topLeft, gaplessPlayback: true),
          ),
        ),
        Image(image: image, fit: BoxFit.contain, alignment: art.alignment, gaplessPlayback: true),
      ],
    );
  }
}

/// Tea steam: three wisps rising while Iroh "thinks".
class SteamIndicator extends StatefulWidget {
  const SteamIndicator({super.key, required this.visible});

  final bool visible;

  @override
  State<SteamIndicator> createState() => SteamIndicatorState();
}

class SteamIndicatorState extends State<SteamIndicator> with SingleTickerProviderStateMixin {
  late final AnimationController _rise = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didUpdateWidget(SteamIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) {
      unawaited(_rise.repeat());
    } else if (!widget.visible) {
      _rise.stop();
    }
  }

  @override
  void dispose() {
    _rise.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.visible) return const SizedBox.shrink();
    return Semantics(
      label: 'Iroh is thinking',
      child: CustomPaint(size: const Size(40, 22), painter: SteamPainter(_rise, context.nomadColors.inkTertiary)),
    );
  }
}

class SteamPainter extends CustomPainter {
  SteamPainter(this.t, this.color) : super(repaint: t);

  final Animation<double> t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < 3; i++) {
      final phase = (t.value + i / 3) % 1;
      final paint = Paint()
        ..color = color.withValues(alpha: (1 - phase) * 0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round;
      final x = 8.0 + i * 12;
      final path = Path()..moveTo(x, size.height);
      for (var y = size.height; y > size.height * (1 - phase) - 2; y -= 2) {
        path.lineTo(x + math.sin((y / size.height) * math.pi * 2 + phase * 6) * 2.5, y);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(SteamPainter old) => old.color != color;
}

/// In 4 s, hold 4 s, out 6 s, four rounds. Reduced motion: the words and a
/// count only, no growing circle.
class BreathingGuide extends StatefulWidget {
  const BreathingGuide({super.key, this.onDone, this.speak, this.warm});

  /// He says each phase aloud ("Breathe in"), for eyes closed.
  final void Function(String line)? speak;
  final void Function(List<String> lines)? warm;

  static const sayIn = 'Breathe in.', sayHold = 'Hold.', sayOut = 'And breathe out, slowly.';
  static const sayDone = 'Well done. Your breath is slower now.';

  /// Called once the four rounds end.
  final VoidCallback? onDone;

  @override
  State<BreathingGuide> createState() => BreathingGuideState();
}

class BreathingGuideState extends State<BreathingGuide> with SingleTickerProviderStateMixin {
  static const _in = 4, _hold = 4, _out = 6, _rounds = 4;
  static const _cycle = _in + _hold + _out;

  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: _cycle * _rounds),
  );

  /// The phase last felt: -1 none, 0 in, 1 hold, 2 out.
  int _felt = -1;

  @override
  void initState() {
    super.initState();
    _clock.addListener(_feel);
    widget.warm?.call(const [
      BreathingGuide.sayIn,
      BreathingGuide.sayHold,
      BreathingGuide.sayOut,
      BreathingGuide.sayDone,
    ]);
    unawaited(
      _clock.forward().then((_) {
        if (!mounted) return;
        widget.speak?.call(BreathingGuide.sayDone);
        NomadHaptics.done();
        widget.onDone?.call();
      }, onError: (Object _) {}),
    );
  }

  /// Breathing you can feel, eyes closed: the phone swells as you breathe in,
  /// is still while you hold, and fades as you breathe out.
  void _feel() {
    if (_clock.isCompleted) return;
    final s = (_clock.value * _cycle * _rounds) % _cycle;
    final phase = s < _in ? 0 : (s < _in + _hold ? 1 : 2);
    if (phase == _felt) return;
    _felt = phase;
    switch (phase) {
      case 0:
        widget.speak?.call(BreathingGuide.sayIn);
        NomadHaptics.breathe(inhale: true, length: const Duration(seconds: _in));
      case 1:
        widget.speak?.call(BreathingGuide.sayHold);
      case 2:
        widget.speak?.call(BreathingGuide.sayOut);
        NomadHaptics.breathe(inhale: false, length: const Duration(seconds: _out));
    }
  }

  @override
  void dispose() {
    _clock.removeListener(_feel);
    if (_clock.isAnimating) NomadHaptics.stop();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final reduced = NomadMotion.of(context).reduced;
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: AnimatedBuilder(
        animation: _clock,
        builder: (context, _) {
          final seconds = _clock.value * _cycle * _rounds;
          final done = _clock.isCompleted;
          final round = math.min(seconds ~/ _cycle + 1, _rounds);
          final s = seconds % _cycle;
          final (word, left, size) = done
              ? ('Well done', 0, 0.6)
              : s < _in
              ? ('Breathe in', _in - s, 0.45 + 0.55 * (s / _in))
              : s < _in + _hold
              ? ('Hold', _in + _hold - s, 1.0)
              : ('Breathe out', _cycle - s, 1 - 0.55 * ((s - _in - _hold) / _out));
          return Row(
            children: [
              SizedBox.square(
                dimension: 96,
                child: Center(
                  child: Container(
                    width: 96 * (reduced ? 0.8 : size),
                    height: 96 * (reduced ? 0.8 : size),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: c.stateSelectedBg,
                      border: Border.all(color: c.accentMeadow, width: 2),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NomadText(word, spec: NomadTypeTokens.displayS),
                      NomadText(
                        done ? 'Four slow breaths.' : 'Round $round of $_rounds${left > 0 ? ' · ${left.ceil()}' : ''}',
                        spec: NomadTypeTokens.bodyS,
                        color: c.inkSecondary,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Care's entry to Iroh: the tea fields, one sentence, one tap.
class IrohCard extends StatelessWidget {
  const IrohCard({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final mq = MediaQuery.of(context);
    return Semantics(
      button: true,
      label: 'Talk to Uncle Iroh',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: c.surfaceCard,
            borderRadius: BorderRadius.circular(NomadRadiusTokens.card),
            border: Border.all(color: c.lineHairline),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(NomadRadiusTokens.card),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(
                  aspectRatio: 2.1,
                  child: Image(
                    image: IrohArt.teaFields.provider(cacheWidth: (mq.size.width * mq.devicePixelRatio).round()),
                    fit: BoxFit.cover,
                    alignment: IrohArt.teaFields.alignment,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 12, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const NomadText('Uncle Iroh', spec: NomadTypeTokens.titleL),
                            const SizedBox(height: 2),
                            NomadText(
                              'Not feeling right? Sit with him: your plan one step at a time, your medicines, a few slow breaths.',
                              spec: NomadTypeTokens.bodyS,
                              color: c.inkSecondary,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Transform.flip(flipX: true, child: NomadIcon(NomadGlyphs.back, size: 18, color: c.inkTertiary)),
                    ],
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
