import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

import '../theme/nomad_theme.dart';
import '../tokens/nomad_tokens.g.dart';

/// Card (handoff §6): `surface.card`, radius 18, padding 16.
/// Dark: hairline border. Light: `elevation.lift`.
class NomadCard extends StatelessWidget {
  const NomadCard({super.key, required this.child, this.padding = const EdgeInsets.all(16)})
    : _radius = NomadRadiusTokens.card;

  /// Timeline focus card: radius 20, padding 12/12/12/14.
  const NomadCard.focus({super.key, required this.child})
    : padding = const EdgeInsets.fromLTRB(14, 12, 12, 12),
      _radius = NomadRadiusTokens.focusCard;

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double _radius;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final lifted = c.elevationLift.isNotEmpty;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.surfaceCard,
        borderRadius: BorderRadius.circular(_radius),
        border: lifted ? null : Border.all(color: c.lineHairline),
        boxShadow: lifted ? c.elevationLift : null,
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// OutlineCard: 1.5 dp dashed `line.strong`, transparent. For missing / undated items.
class NomadOutlineCard extends StatelessWidget {
  const NomadOutlineCard({super.key, required this.child, this.padding = const EdgeInsets.fromLTRB(14, 12, 12, 12)});

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: DashedRRectPainter(color: context.nomadColors.lineStrong, radius: NomadRadiusTokens.card),
      child: Padding(padding: padding, child: child),
    );
  }
}

class DashedRRectPainter extends CustomPainter {
  DashedRRectPainter({required this.color, required this.radius, this.strokeWidth = 1.5, this.dash = 5, this.gap = 4});

  final Color color;
  final double radius;
  final double strokeWidth;
  final double dash;
  final double gap;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(strokeWidth / 2);
    final source = Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
    final dashed = Path();
    for (final PathMetric metric in source.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        dashed.addPath(metric.extractPath(d, d + dash), Offset.zero);
        d += dash + gap;
      }
    }
    canvas.drawPath(
      dashed,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );
  }

  @override
  bool shouldRepaint(DashedRRectPainter old) => old.color != color || old.radius != radius;
}
