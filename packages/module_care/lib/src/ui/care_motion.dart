import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

/// Rises into place once, [index] steps after its siblings (a list that
/// arrives top to bottom). Reduced motion: it is simply there.
class Arrive extends StatefulWidget {
  const Arrive({super.key, required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  State<Arrive> createState() => _ArriveState();
}

class _ArriveState extends State<Arrive> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: NomadMotionTokens.driftMedium);
  Timer? _wait;

  @override
  void initState() {
    super.initState();
    // The later rows wait a little; past the eighth they arrive together.
    final delay = NomadMotionTokens.driftStagger * (widget.index.clamp(0, 8) * 1.6).round();
    _wait = Timer(delay, () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (NomadMotion.of(context).reduced) return widget.child;
    final t = CurvedAnimation(parent: _c, curve: NomadMotionTokens.driftCurve);
    return FadeTransition(
      opacity: t,
      child: AnimatedBuilder(
        animation: t,
        builder: (context, child) => Transform.translate(offset: Offset(0, 18 * (1 - t.value)), child: child),
        child: widget.child,
      ),
    );
  }
}

/// A short word at the bottom of the screen that leaves by itself: "Plan
/// saved". Drawn over whatever page is showing, so it survives leaving one.
void showCareToast(BuildContext context, String text, {IconData icon = Icons.check_circle_outline}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _Toast(text: text, icon: icon, onGone: () => entry.remove()),
  );
  overlay.insert(entry);
}

class _Toast extends StatefulWidget {
  const _Toast({required this.text, required this.icon, required this.onGone});

  final String text;
  final IconData icon;
  final VoidCallback onGone;

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: NomadMotionTokens.driftShort);
  Timer? _stay;

  @override
  void initState() {
    super.initState();
    unawaited(_c.forward());
    _stay = Timer(const Duration(milliseconds: 2600), () async {
      if (!mounted) return;
      await _c.reverse();
      widget.onGone();
    });
  }

  @override
  void dispose() {
    _stay?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final t = CurvedAnimation(parent: _c, curve: NomadMotionTokens.driftCurve);
    final reduced = NomadMotion.of(context).reduced;
    return Positioned(
      left: 20,
      right: 20,
      bottom: 96 + MediaQuery.paddingOf(context).bottom,
      child: IgnorePointer(
        child: FadeTransition(
          opacity: t,
          child: AnimatedBuilder(
            animation: t,
            builder: (context, child) =>
                Transform.translate(offset: Offset(0, reduced ? 0 : 16 * (1 - t.value)), child: child),
            child: Center(
              child: Semantics(
                liveRegion: true,
                child: Material(
                  color: c.inkPrimary,
                  borderRadius: BorderRadius.circular(28),
                  elevation: 6,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 18, 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(widget.icon, size: 20, color: c.surfaceGround),
                        const SizedBox(width: 10),
                        Flexible(
                          child: NomadText(widget.text, spec: NomadTypeTokens.labelM, color: c.surfaceGround),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
