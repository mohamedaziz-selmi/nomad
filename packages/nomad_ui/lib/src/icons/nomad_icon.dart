import 'package:flutter/widgets.dart';
import 'package:path_parsing/path_parsing.dart';

/// A shared outline icon on the 24 grid (1.8 stroke, round caps/joins).
@immutable
class NomadGlyph {
  const NomadGlyph(this.pathData, {this.fillData});

  /// SVG path data, stroked.
  final String pathData;

  /// Optional SVG path data, filled.
  final String? fillData;
}

/// Shared icon set. Module icons follow the same grid and stroke.
abstract final class NomadGlyphs {
  static const journey = NomadGlyph('M12 3.5v7.5M6.5 10.5h11L12 19.5z');
  static const bookings = NomadGlyph(
    'M5 5h14a1 1 0 0 1 1 1v13a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1zM4 10h16M8 3v4M16 3v4M9 15l2 2 4-4',
  );
  static const events = NomadGlyph(
    'M3 7.5A1.5 1.5 0 0 1 4.5 6h15A1.5 1.5 0 0 1 21 7.5V10a2 2 0 0 0 0 4v2.5a1.5 1.5 0 0 1-1.5 1.5h-15A1.5 1.5 0 0 1 3 16.5V14a2 2 0 0 0 0-4zM15 6v12',
  );
  static const groups = NomadGlyph(
    'M9 11a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM3.5 20a5.5 5.5 0 0 1 11 0M16 5.3a3 3 0 0 1 0 5.4M20.5 20a5.5 5.5 0 0 0-3.5-5.1',
  );
  static const care = NomadGlyph(
    'M12 20.5s-7.5-4.6-7.5-10.3A4.2 4.2 0 0 1 12 7.6a4.2 4.2 0 0 1 7.5 2.6c0 5.7-7.5 10.3-7.5 10.3zM12 10v5M9.5 12.5h5',
  );
  static const tag = NomadGlyph('M20 6H9l-5 6 5 6h11a1 1 0 0 0 1-1V7a1 1 0 0 0-1-1zM9.5 12h.01');
  static const clock = NomadGlyph('M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7.5V12l3 2');
  static const back = NomadGlyph('M14.5 5.5L8 12l6.5 6.5');
  static const close = NomadGlyph('M6 6l12 12M18 6L6 18');
  static const up = NomadGlyph('M6 14.5l6-6 6 6');
  static const sound = NomadGlyph(
    'M4 9.5h3.5L12 5.5v13l-4.5-4H4zM15.5 9a4.2 4.2 0 0 1 0 6M18.2 6.5a7.8 7.8 0 0 1 0 11',
  );
  static const soundOff = NomadGlyph('M4 9.5h3.5L12 5.5v13l-4.5-4H4zM16 9.5l5 5M21 9.5l-5 5');
  static const alert = NomadGlyph('M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7.5v5.5M12 16.5h.01');
  static const check = NomadGlyph('M5 12.5l4.5 4.5L19 7.5');
  static const copy = NomadGlyph(
    'M9 9h10a1 1 0 0 1 1 1v10a1 1 0 0 1-1 1H9a1 1 0 0 1-1-1V10a1 1 0 0 1 1-1zM5 15h-.5a.5.5 0 0 1-.5-.5v-10a.5.5 0 0 1 .5-.5h10a.5.5 0 0 1 .5.5V5',
  );
  static const phone = NomadGlyph(
    'M5 4h3.5L10 8.5 7.75 10a11 11 0 0 0 6.25 6.25L15.5 14l4.5 1.5V19a1.5 1.5 0 0 1-1.5 1.5A16 16 0 0 1 3.5 5.5 1.5 1.5 0 0 1 5 4z',
  );
  static const message = NomadGlyph('M5 5h14a1 1 0 0 1 1 1v10a1 1 0 0 1-1 1H9l-5 4V6a1 1 0 0 1 1-1z');
  static const pin = NomadGlyph(
    'M12 21s-6.5-5.6-6.5-11a6.5 6.5 0 0 1 13 0c0 5.4-6.5 11-6.5 11zM12 12.5a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z',
  );
  static const person = NomadGlyph('M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4.5 20.5a7.5 7.5 0 0 1 15 0');
}

/// Renders a [NomadGlyph]. Size and colour default to the ambient [IconTheme].
/// Icons don't follow text scale (handoff §2.2).
class NomadIcon extends StatelessWidget {
  const NomadIcon(this.glyph, {super.key, this.size, this.color, this.strokeWidth = 1.8, this.semanticLabel});

  final NomadGlyph glyph;
  final double? size;
  final Color? color;
  final double strokeWidth;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final s = size ?? theme.size ?? 24;
    final c = color ?? theme.color ?? const Color(0xFF000000);
    final icon = SizedBox.square(
      dimension: s,
      child: CustomPaint(painter: _GlyphPainter(glyph, c, strokeWidth)),
    );
    if (semanticLabel == null) return ExcludeSemantics(child: icon);
    return Semantics(
      label: semanticLabel,
      child: ExcludeSemantics(child: icon),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.glyph, this.color, this.strokeWidth);

  final NomadGlyph glyph;
  final Color color;
  final double strokeWidth;

  static final Map<String, Path> _cache = {};

  static Path _parse(String data) => _cache.putIfAbsent(data, () {
    final proxy = _PathProxy();
    writeSvgPathDataToPath(data, proxy);
    return proxy.path;
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final fill = glyph.fillData;
    if (fill != null) {
      canvas.drawPath(_parse(fill), Paint()..color = color);
    }
    canvas.drawPath(
      _parse(glyph.pathData),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.glyph != glyph || old.color != color || old.strokeWidth != strokeWidth;
}

class _PathProxy extends PathProxy {
  final Path path = Path();

  @override
  void close() => path.close();

  @override
  void cubicTo(double x1, double y1, double x2, double y2, double x3, double y3) =>
      path.cubicTo(x1, y1, x2, y2, x3, y3);

  @override
  void lineTo(double x, double y) => path.lineTo(x, y);

  @override
  void moveTo(double x, double y) => path.moveTo(x, y);
}
