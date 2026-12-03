import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/material.dart' show Theme, ThemeExtension;

import '../tokens/nomad_tokens.g.dart';

/// The four motion personalities (handoff §7) as a theme extension.
///
/// Always read it through [NomadMotion.of], which applies reduced motion:
/// `MediaQuery.disableAnimations` or the in-app [ReducedMotion] setting turns
/// every Drift/Pack duration to zero. Use [fade] where a hard cut would confuse.
@immutable
class NomadMotion extends ThemeExtension<NomadMotion> {
  const NomadMotion({
    required this.reduced,
    required this.driftCurve,
    required this.driftShort,
    required this.driftMedium,
    required this.driftCinematic,
    required this.driftStagger,
    required this.packSpring,
    required this.packShort,
    required this.packMedium,
    required this.packFlight,
    required this.composureCurve,
    required this.fade,
  });

  static final NomadMotion standard = NomadMotion(
    reduced: false,
    driftCurve: NomadMotionTokens.driftCurve,
    driftShort: NomadMotionTokens.driftShort,
    driftMedium: NomadMotionTokens.driftMedium,
    driftCinematic: NomadMotionTokens.driftCinematic,
    driftStagger: NomadMotionTokens.driftStagger,
    packSpring: SpringDescription.withDampingRatio(
      mass: 1,
      stiffness: NomadMotionTokens.packSpringStiffness,
      ratio: NomadMotionTokens.packSpringDampingRatio,
    ),
    packShort: NomadMotionTokens.packShort,
    packMedium: NomadMotionTokens.packMedium,
    packFlight: NomadMotionTokens.packFlight,
    composureCurve: NomadMotionTokens.composureCurve,
    fade: const Duration(milliseconds: 150),
  );

  final bool reduced;

  /// Drift — exploration: fluid, curved, no overshoot.
  final Curve driftCurve;
  final Duration driftShort;
  final Duration driftMedium;
  final Duration driftCinematic;
  final Duration driftStagger;

  /// Pack — Carry: precise, physical, firm spring.
  final SpringDescription packSpring;
  final Duration packShort;
  final Duration packMedium;
  final Duration packFlight;

  /// Composure — Uncle Iroh, Care's assistant.
  final Curve composureCurve;

  /// Crossfade used instead of a cut under reduced motion (150 ms).
  final Duration fade;

  /// Pack spring as a [Curve] over a fixed duration (e.g. sheets, Kit tag width).
  Curve get packCurve => SpringCurve(packSpring);

  /// Nav indicator only: Drift short with the one permitted overshoot (≈1.04).
  Curve get navIndicatorCurve => const Cubic(0.3, 1.4, 0.5, 1.0);

  /// Still — emergency: nothing moves.
  Duration get still => Duration.zero;

  NomadMotion get asReduced => NomadMotion(
    reduced: true,
    driftCurve: driftCurve,
    driftShort: Duration.zero,
    driftMedium: Duration.zero,
    driftCinematic: Duration.zero,
    driftStagger: Duration.zero,
    packSpring: packSpring,
    packShort: Duration.zero,
    packMedium: Duration.zero,
    packFlight: Duration.zero,
    composureCurve: composureCurve,
    fade: fade,
  );

  static NomadMotion of(BuildContext context) {
    final base = Theme.of(context).extension<NomadMotion>() ?? standard;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) == true || ReducedMotion.of(context);
    return reduce ? base.asReduced : base;
  }

  @override
  NomadMotion copyWith() => this;

  @override
  NomadMotion lerp(covariant NomadMotion? other, double t) => t < 0.5 ? this : (other ?? this);
}

/// In-app "reduce motion" setting, OR-ed with the OS setting.
class ReducedMotion extends InheritedWidget {
  const ReducedMotion({super.key, required this.enabled, required super.child});

  final bool enabled;

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ReducedMotion>()?.enabled ?? false;

  @override
  bool updateShouldNotify(ReducedMotion oldWidget) => enabled != oldWidget.enabled;
}

/// A critically-damped-ish spring, normalised to t ∈ [0, 1] over its settle time.
class SpringCurve extends Curve {
  SpringCurve(this.spring) : _settle = _settleTime(spring);

  final SpringDescription spring;
  final double _settle;

  static double _settleTime(SpringDescription s) {
    final sim = SpringSimulation(s, 0, 1, 0, tolerance: const Tolerance(distance: 0.001, velocity: 0.01));
    var t = 0.0;
    while (!sim.isDone(t) && t < 3) {
      t += 1 / 240;
    }
    return t;
  }

  @override
  double transformInternal(double t) {
    final sim = SpringSimulation(spring, 0, 1, 0);
    return sim.x(t * _settle);
  }
}

/// [AnimatedSize] that steps aside when motion is reduced. (AnimatedSize with
/// a zero duration completes inside its own layout and asserts.)
class MotionSize extends StatelessWidget {
  const MotionSize({
    super.key,
    required this.duration,
    required this.child,
    this.curve = Curves.linear,
    this.alignment = Alignment.center,
  });

  final Duration duration;
  final Curve curve;
  final AlignmentGeometry alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) => duration == Duration.zero
      ? child
      : AnimatedSize(duration: duration, curve: curve, alignment: alignment, child: child);
}
