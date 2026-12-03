import 'package:flutter/widgets.dart';

import '../icons/nomad_icon.dart';
import '../text/nomad_text.dart';
import '../theme/nomad_theme.dart';
import '../tokens/nomad_tokens.g.dart';

enum KitTokenVariant {
  /// Carried and stored on the device: secondary fill.
  packed,

  /// Reference only (opens online): 1.5 dp `line.strong` inset outline.
  hollow,

  /// In flight towards the Kit tag: primary fill.
  flying,

  /// Large token for a completed journey (filed into Me).
  journey,
}

/// The luggage-tag shape (handoff §6): point on the left, hole at 9 dp.
/// Always shows a label and a reference code.
class KitToken extends StatelessWidget {
  const KitToken({super.key, required this.label, required this.referenceCode, this.variant = KitTokenVariant.packed});

  final String label;

  /// Shown in mono. Empty string hides the separator.
  final String referenceCode;
  final KitTokenVariant variant;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final large = variant == KitTokenVariant.journey;
    final (fill, fg, outline) = switch (variant) {
      KitTokenVariant.packed => (c.actionSecondaryBg, c.inkPrimary, null),
      KitTokenVariant.hollow => (const Color(0x00000000), c.inkSecondary, c.lineStrong),
      KitTokenVariant.flying => (c.actionPrimaryBg, c.actionPrimaryFg, null),
      KitTokenVariant.journey => (c.actionSecondaryBg, c.inkPrimary, c.lineStrong),
    };
    final height = large ? 44.0 : 30.0;
    return Semantics(
      label: referenceCode.isEmpty ? label : '$label, reference $referenceCode',
      excludeSemantics: true,
      child: CustomPaint(
        painter: LuggageTagPainter(fill: fill, outline: outline, hole: fg.withValues(alpha: 0.5)),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: height),
          child: Padding(
            padding: EdgeInsets.fromLTRB(large ? 24 : 19, 6, large ? 16 : 12, 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  flex: 3,
                  child: NomadText(
                    label,
                    spec: large ? NomadTypeTokens.titleM : NomadTypeTokens.labelM.withSize(12),
                    color: fg,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (referenceCode.isNotEmpty) ...[
                  NomadText(' · ', spec: NomadTypeTokens.monoM.withSize(11.5), color: fg),
                  // The code may shrink too (large text): it ellipsises after the label.
                  Flexible(
                    child: NomadText(
                      referenceCode,
                      spec: NomadTypeTokens.monoM.withSize(11.5),
                      color: fg,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Small 46 × 34 tile used in Kit rows (no text).
class KitTokenTile extends StatelessWidget {
  const KitTokenTile({super.key, this.hollow = false});

  final bool hollow;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return SizedBox(
      width: 46,
      height: 34,
      child: CustomPaint(
        painter: LuggageTagPainter(
          fill: hollow ? const Color(0x00000000) : c.actionSecondaryBg,
          outline: hollow ? c.lineStrong : null,
          hole: c.inkTertiary.withValues(alpha: 0.6),
          point: 10,
        ),
      ),
    );
  }
}

class LuggageTagPainter extends CustomPainter {
  LuggageTagPainter({required this.fill, required this.hole, this.outline, this.point = 9, this.radius = 8});

  final Color fill;
  final Color hole;
  final Color? outline;
  final double point;
  final double radius;

  Path _shape(Size s) {
    final r = radius.clamp(0, s.height / 2).toDouble();
    return Path()
      ..moveTo(0, s.height / 2)
      ..lineTo(point, 0)
      ..lineTo(s.width - r, 0)
      ..arcToPoint(Offset(s.width, r), radius: Radius.circular(r))
      ..lineTo(s.width, s.height - r)
      ..arcToPoint(Offset(s.width - r, s.height), radius: Radius.circular(r))
      ..lineTo(point, s.height)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final path = _shape(size);
    canvas.drawPath(path, Paint()..color = fill);
    if (outline != null) {
      canvas.save();
      canvas.clipPath(path);
      canvas.drawPath(
        path,
        Paint()
          ..color = outline!
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3, // inset 1.5 dp: half the stroke is clipped away
      );
      canvas.restore();
    }
    canvas.drawCircle(Offset(point + 3, size.height / 2), 3, Paint()..color = hole);
  }

  @override
  bool shouldRepaint(LuggageTagPainter old) =>
      old.fill != fill || old.hole != hole || old.outline != outline || old.point != point;
}

/// "Carry" (handoff §6, timeline / module rows): outline pill with the tag icon.
/// 40 dp visual, 48 dp target. Pressed: scale 0.98 (Pack short).
class CarryButton extends StatefulWidget {
  const CarryButton({super.key, required this.onPressed, this.label = 'Carry'});

  final VoidCallback onPressed;
  final String label;

  @override
  State<CarryButton> createState() => _CarryButtonState();
}

class _CarryButtonState extends State<CarryButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final motion = context.nomadMotion;
    return Semantics(
      button: true,
      label: '${widget.label} into your kit',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: widget.onPressed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: NomadSizeTokens.minTouch),
          child: Center(
            widthFactor: 1,
            child: AnimatedScale(
              scale: _pressed ? 0.98 : 1,
              duration: motion.packShort,
              child: Container(
                height: NomadSizeTokens.buttonCompact,
                padding: const EdgeInsets.fromLTRB(11, 0, 14, 0),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: c.lineStrong),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    NomadIcon(NomadGlyphs.tag, size: 16, color: c.inkPrimary),
                    const SizedBox(width: 6),
                    NomadText(widget.label, spec: NomadTypeTokens.labelM.withSize(13), maxLines: 1),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "In kit" mark on a row once its token has landed. Hollow = reference only.
class InKitMark extends StatelessWidget {
  const InKitMark({super.key, this.referenceOnly = false});

  final bool referenceOnly;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final fg = referenceOnly ? c.inkSecondary : c.inkPrimary;
    return Semantics(
      label: referenceOnly ? 'In your kit, reference only' : 'In your kit',
      excludeSemantics: true,
      child: CustomPaint(
        painter: LuggageTagPainter(
          fill: referenceOnly ? const Color(0x00000000) : c.actionSecondaryBg,
          outline: referenceOnly ? c.lineStrong : null,
          hole: fg.withValues(alpha: 0.5),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(19, 7, 12, 7),
          child: NomadText(
            referenceOnly ? 'In kit · reference only' : 'In kit',
            spec: NomadTypeTokens.labelM.withSize(12),
            color: fg,
            maxLines: 1,
          ),
        ),
      ),
    );
  }
}
