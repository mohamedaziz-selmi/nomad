import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

/// HeroRegion (handoff §6): illustrated header, Journey only. 260 / 168 dp or
/// hidden (decided by [NomadLayout.heroHeight]). No text on the art except the
/// chips laid over it; 100 dp top scrim for the status bar; 60 dp fade into the
/// ground. Art follows the journey state × theme.
///
/// P3 atmosphere (handoff §7): preparing → travelling is a 1300 ms "lift-off" —
/// light: the same image pans from Aang & Katara looking up to Appa in the
/// sky; dark: moon-ice crossfades to moon-flight while the new layer rises
/// 36 dp. Other changes crossfade in 600 ms; reduced motion 150 ms. Any touch
/// completes it instantly. No parallax, no blur; two images at most.
class HeroRegion extends StatefulWidget {
  const HeroRegion({super.key, required this.art, required this.height, this.overlay, this.fade = 60});

  final HeroArt art;
  final double height;
  final Widget? overlay;

  /// Height of the fade into the ground (taller heroes get a longer, softer one).
  final double fade;

  static HeroArt artFor(JourneyState state, Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return switch (state) {
      JourneyState.travelling => dark ? NomadArt.travellingDark : NomadArt.travellingLight,
      JourneyState.preparing => dark ? NomadArt.preparingDark : NomadArt.preparingLight,
      JourneyState.none => dark ? NomadArt.restNight : NomadArt.restDay,
      JourneyState.firstLaunch => dark ? NomadArt.icebergDark : NomadArt.valleyLight,
      JourneyState.completed => NomadArt.completed,
    };
  }

  @override
  State<HeroRegion> createState() => _HeroRegionState();
}

enum _Change { crossfade, pan, rise }

class _HeroRegionState extends State<HeroRegion> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, value: 1);
  HeroArt? _from;
  _Change _change = _Change.crossfade;

  @override
  void didUpdateWidget(HeroRegion old) {
    super.didUpdateWidget(old);
    if (old.art == widget.art) return;
    final motion = NomadMotion.of(context);
    _from = old.art;
    final liftOff = old.art == NomadArt.preparingLight && widget.art == NomadArt.travellingLight;
    final liftOffDark = old.art == NomadArt.preparingDark && widget.art == NomadArt.travellingDark;
    _change = motion.reduced
        ? _Change.crossfade
        : liftOff
        ? _Change.pan
        : liftOffDark
        ? _Change.rise
        : _Change.crossfade;
    _c.duration = motion.reduced
        ? motion.fade
        : (_change == _Change.crossfade ? const Duration(milliseconds: 600) : motion.driftCinematic);
    _c.forward(from: 0).whenCompleteOrCancel(() {
      if (mounted) setState(() => _from = null);
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Widget _image(HeroArt art, {Alignment? alignment}) {
    final width = MediaQuery.sizeOf(context).width;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Image(
      image: art.provider(cacheWidth: (width * dpr).round()),
      fit: BoxFit.fitWidth,
      alignment: alignment ?? art.alignment,
      width: width,
      height: double.infinity,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final motion = NomadMotion.of(context);
    return Listener(
      // Content stays interactive; a touch finishes the transition at once.
      onPointerDown: (_) {
        if (_c.isAnimating) _c.value = 1;
      },
      // Height eases between states (e.g. the tall empty-state hero → the line's).
      child: AnimatedContainer(
        height: widget.height,
        duration: motion.reduced ? Duration.zero : motion.driftMedium,
        curve: motion.driftCurve,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ExcludeSemantics(
              child: ColoredBox(
                color: c.surfaceSunken,
                child: AnimatedBuilder(
                  animation: _c,
                  builder: (context, _) {
                    final from = _from;
                    final t = motion.driftCurve.transform(_c.value);
                    if (from == null || _c.value >= 1) return _image(widget.art);
                    switch (_change) {
                      case _Change.pan:
                        // Same image: the crop travels from the bottom (preparing) to the top (travelling).
                        return _image(widget.art, alignment: Alignment.lerp(from.alignment, widget.art.alignment, t));
                      case _Change.rise:
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            Opacity(opacity: 1 - t, child: _image(from)),
                            Opacity(
                              opacity: t,
                              child: Transform.translate(offset: Offset(0, 36 * (1 - t)), child: _image(widget.art)),
                            ),
                          ],
                        );
                      case _Change.crossfade:
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            _image(from),
                            Opacity(opacity: _c.value, child: _image(widget.art)),
                          ],
                        );
                    }
                  },
                ),
              ),
            ),
            // Status bar legibility.
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 100,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x6B000000), Color(0x00000000)],
                  ),
                ),
              ),
            ),
            // Art yields into the ground.
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              height: widget.fade,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    // Eased, not a flat two-stop ramp: the art lets go gradually.
                    colors: [
                      c.surfaceGround.withValues(alpha: 0),
                      c.surfaceGround.withValues(alpha: 0.35),
                      c.surfaceGround.withValues(alpha: 0.8),
                      c.surfaceGround,
                    ],
                    stops: const [0, 0.4, 0.75, 1],
                  ),
                ),
              ),
            ),
            ?widget.overlay,
          ],
        ),
      ),
    );
  }
}
