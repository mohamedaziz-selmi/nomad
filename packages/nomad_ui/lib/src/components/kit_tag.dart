import 'package:flutter/material.dart';

import '../icons/nomad_icon.dart';
import '../theme/nomad_motion.dart';
import '../theme/nomad_theme.dart';
import '../theme/nomad_typography.dart';
import '../tokens/nomad_tokens.g.dart';

enum KitTagMode {
  /// Icon + count (min 84 dp).
  rest,

  /// Item token, e.g. "Alfama ticket · Show QR" (up to 270 dp).
  lean,

  /// "Added · Dinner" for 2.4 s, meadow text.
  flash,

  /// Kit sheet open: "Close kit".
  open,
}

/// Kit tag (handoff §2.3): 40 dp tab attached to the top edge of the bar at
/// left 12 dp, same colour as the bar, radius 14 on the top corners only.
/// Width changes with Pack medium.
class KitTag extends StatefulWidget {
  const KitTag({super.key, required this.count, required this.mode, required this.onTap, this.message, this.bump = 0});

  final int count;
  final KitTagMode mode;
  final String? message;
  final VoidCallback onTap;

  /// Changes on every landing: the tag bumps 1 → 1.06 → 1 (Pack spring).
  final int bump;

  @override
  State<KitTag> createState() => _KitTagState();
}

class _KitTagState extends State<KitTag> with SingleTickerProviderStateMixin {
  late final AnimationController _bump = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));
  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.06).chain(CurveTween(curve: Curves.easeOut)), weight: 30),
    TweenSequenceItem(
      tween: Tween(begin: 1.06, end: 1.0).chain(CurveTween(curve: SpringCurve(NomadMotion.standard.packSpring))),
      weight: 70,
    ),
  ]).animate(_bump);

  @override
  void didUpdateWidget(KitTag old) {
    super.didUpdateWidget(old);
    if (widget.bump != old.bump && !NomadMotion.of(context).reduced) _bump.forward(from: 0);
  }

  @override
  void dispose() {
    _bump.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.count;
    final mode = widget.mode;
    final message = widget.message;
    final onTap = widget.onTap;
    final c = context.nomadColors;
    final motion = context.nomadMotion;
    final text = switch (mode) {
      KitTagMode.rest => null,
      KitTagMode.open => 'Close kit',
      KitTagMode.lean || KitTagMode.flash => message,
    };
    final lifted = c.elevationLift.isNotEmpty;
    return Semantics(
      button: true,
      label: mode == KitTagMode.open
          ? 'Close kit'
          : 'Kit, $count ${count == 1 ? 'item' : 'items'}${text != null ? ', $text' : ''}',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ScaleTransition(
          scale: _scale,
          alignment: Alignment.bottomCenter,
          child: MotionSize(
            duration: motion.packMedium,
            curve: motion.packCurve,
            alignment: Alignment.bottomLeft,
            child: Container(
              foregroundDecoration: _TagOutline(c.lineStrong),
              height: NomadSizeTokens.kitTagH,
              constraints: const BoxConstraints(minWidth: NomadSizeTokens.kitTagMinW, maxWidth: 270),
              padding: const EdgeInsets.fromLTRB(11, 0, 14, 0),
              decoration: BoxDecoration(
                color: c.surfaceNav,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
                boxShadow: lifted
                    ? [
                        BoxShadow(
                          offset: const Offset(0, -8),
                          blurRadius: 16,
                          spreadRadius: -10,
                          color: c.elevationLift.last.color,
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  NomadIcon(NomadGlyphs.tag, size: 19, color: c.navActive),
                  const SizedBox(width: 9),
                  Text(
                    '$count',
                    style: NomadTypography.styleFor(
                      NomadTypeTokens.monoM,
                      color: c.inkPrimary,
                    ).copyWith(fontWeight: FontWeight.w600),
                  ),
                  if (text != null) ...[
                    const SizedBox(width: 9),
                    Flexible(
                      child: MediaQuery.withClampedTextScaling(
                        maxScaleFactor: 1.15,
                        child: Text(
                          text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: NomadTypography.styleFor(
                            NomadTypeTokens.labelM.withSize(13),
                            color: mode == KitTagMode.flash ? c.accentMeadow : c.inkPrimary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Kit when docked flat into the bar (text scale ≥ 1.3 or a module asked
/// for `dockKit`). Same affordance, laid out like a tab.
class KitDockedSlot extends StatelessWidget {
  const KitDockedSlot({super.key, required this.count, required this.open, required this.onTap});

  final int count;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Semantics(
      button: true,
      label: open ? 'Close kit' : 'Kit, $count ${count == 1 ? 'item' : 'items'}',
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        containedInkWell: true,
        highlightShape: BoxShape.rectangle,
        child: Padding(
          padding: const EdgeInsets.only(top: 13),
          child: Column(
            children: [
              NomadIcon(open ? NomadGlyphs.close : NomadGlyphs.tag, size: 22, color: c.navActive),
              const SizedBox(height: 8),
              MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.15,
                child: Text(
                  '$count',
                  style: NomadTypography.styleFor(NomadTypeTokens.monoM.withSize(12), color: c.inkPrimary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Hairline along the top and sides only: the tag's bottom edge joins the bar.
class _TagOutline extends Decoration {
  const _TagOutline(this.color);

  final Color color;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _TagOutlinePainter(color);
}

class _TagOutlinePainter extends BoxPainter {
  _TagOutlinePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size;
    if (size == null) return;
    const r = 14.0;
    final rect = (offset & size).deflate(0.5);
    final path = Path()
      ..moveTo(rect.left, rect.bottom)
      ..lineTo(rect.left, rect.top + r)
      ..arcToPoint(Offset(rect.left + r, rect.top), radius: const Radius.circular(r))
      ..lineTo(rect.right - r, rect.top)
      ..arcToPoint(Offset(rect.right, rect.top + r), radius: const Radius.circular(r))
      ..lineTo(rect.right, rect.bottom);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }
}
