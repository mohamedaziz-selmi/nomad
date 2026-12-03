import 'package:flutter/widgets.dart';

/// Paints the 2 dp focus ring, offset 2 dp outside the child, without
/// changing layout (handoff §6: focused = 2 dp `state.focusRing` offset 2).
class FocusRing extends StatelessWidget {
  const FocusRing({super.key, required this.visible, required this.color, required this.radius, required this.child});

  final bool visible;
  final Color color;
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(foregroundPainter: visible ? _RingPainter(color, radius) : null, child: child);
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.color, this.radius);

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    const offset = 2.0, stroke = 2.0;
    final rect = (Offset.zero & size).inflate(offset + stroke / 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(radius + offset + stroke / 2)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.color != color || old.radius != radius;
}
