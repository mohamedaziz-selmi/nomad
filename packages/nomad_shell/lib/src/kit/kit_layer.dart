import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

/// The Kit sheet (handoff §6 KitSheet), shell-owned. Opens above the bar from
/// the Kit tag; its top never rises above status bar + 64 dp, so the SOS key
/// stays clear. Pack medium spring in, drag or Done or back to close.
///
/// The body ([KitContents]) holds the sections.
class KitLayer extends StatefulWidget {
  const KitLayer({
    super.key,
    required this.open,
    required this.count,
    required this.onClose,
    required this.onOpenMe,
    required this.body,
    this.bottomReserve = 0,
  });

  final bool open;
  final int count;
  final VoidCallback onClose;
  final VoidCallback onOpenMe;

  /// Scrolling contents under the header.
  final Widget body;

  /// Space the Kit tag covers at the bottom-left.
  final double bottomReserve;

  @override
  State<KitLayer> createState() => _KitLayerState();
}

class _KitLayerState extends State<KitLayer> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, value: widget.open ? 1 : 0);
  double _sheetHeight = 1;

  @override
  void didUpdateWidget(KitLayer old) {
    super.didUpdateWidget(old);
    if (old.open != widget.open) _settle();
  }

  void _settle() {
    final motion = NomadMotion.of(context);
    if (widget.open) {
      _c.animateTo(1, duration: motion.packMedium, curve: motion.packCurve);
    } else {
      _c.animateTo(0, duration: motion.reduced ? Duration.zero : motion.driftShort, curve: Curves.easeInCubic);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _onDragUpdate(DragUpdateDetails d) {
    _c.value = (_c.value - (d.primaryDelta ?? 0) / _sheetHeight).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    if (v > 700 || _c.value < 0.6) {
      widget.onClose();
      if (!widget.open) _settle();
    } else {
      _settle();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final top = MediaQuery.paddingOf(context).top + 64;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        if (_c.value == 0 && !widget.open) return const SizedBox.shrink();
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                onTap: widget.onClose,
                child: BlockSemantics(
                  child: ColoredBox(color: c.scrim.withValues(alpha: c.scrim.a * _c.value)),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: top,
              bottom: 0,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  _sheetHeight = constraints.maxHeight;
                  return FractionalTranslation(
                    translation: Offset(0, 1 - _c.value),
                    child: _KitSheet(
                      count: widget.count,
                      body: widget.body,
                      bottomReserve: widget.bottomReserve,
                      onDone: widget.onClose,
                      onOpenMe: widget.onOpenMe,
                      onDragUpdate: _onDragUpdate,
                      onDragEnd: _onDragEnd,
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _KitSheet extends StatelessWidget {
  const _KitSheet({
    required this.count,
    required this.body,
    required this.bottomReserve,
    required this.onDone,
    required this.onOpenMe,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final int count;
  final Widget body;
  final double bottomReserve;
  final VoidCallback onDone;
  final VoidCallback onOpenMe;
  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragEndCallback onDragEnd;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final margin = NomadLayout.of(context).screenMargin;
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: 'Kit',
      child: Material(
        color: c.surfaceSheet,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(NomadRadiusTokens.sheet)),
          side: BorderSide(color: c.lineHairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragUpdate: onDragUpdate,
              onVerticalDragEnd: onDragEnd,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const NomadSheetGrabber(),
                  Padding(
                    padding: EdgeInsets.fromLTRB(margin, 6, 16, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Semantics(
                                header: true,
                                child: NomadText('Kit', spec: NomadTypeTokens.displayM.withSize(28)),
                              ),
                              const SizedBox(height: 5),
                              NomadText(
                                '$count carried · sorted by your line',
                                spec: NomadTypeTokens.labelMicro,
                                color: c.inkTertiary,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        NomadButton.secondary(label: 'Me', onPressed: onOpenMe, compact: true),
                        const SizedBox(width: 8),
                        NomadButton.secondary(label: 'Done', onPressed: onDone, compact: true),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}
