import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'emergency_controller.dart';

/// SOS key (handoff §3.1): visual 56 × 36 pill, hit area 64 × 48, `signal.sos`,
/// white "SOS" (`label.m`, letter-spacing 8 %). States: default, pressed
/// (darken 8 %), focused (2 dp white ring + 2 dp red outer). No disabled state.
class SosKey extends StatefulWidget {
  const SosKey({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  State<SosKey> createState() => _SosKeyState();
}

class _SosKeyState extends State<SosKey> {
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final sos = context.nomadColors.signalSos;
    final fill = _pressed ? Color.lerp(sos, const Color(0xFF000000), 0.08)! : sos;
    const hit = NomadSizeTokens.sosKeyHit;
    const visual = NomadSizeTokens.sosKeyVisual;
    return Semantics(
      button: true,
      label: 'Emergency',
      excludeSemantics: true,
      child: FocusableActionDetector(
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onPressed())},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapCancel: () => setState(() => _pressed = false),
          onTapUp: (_) => setState(() => _pressed = false),
          onTap: widget.onPressed,
          child: SizedBox(
            width: hit.width,
            height: hit.height,
            child: Center(
              child: SizedBox(
                width: visual.width,
                height: visual.height,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: fill,
                    borderRadius: BorderRadius.circular(visual.height / 2),
                    border: _focused ? Border.all(color: const Color(0xFFFFFFFF), width: 2) : null,
                    boxShadow: [
                      if (_focused) BoxShadow(color: sos, spreadRadius: 2),
                      const BoxShadow(color: Color(0x40000000), offset: Offset(0, 2), blurRadius: 10),
                    ],
                  ),
                  child: Center(
                    // Signage face, fixed size: the key never scales with text.
                    child: MediaQuery.withNoTextScaling(
                      child: Text(
                        'SOS',
                        style: NomadTypography.styleFor(
                          NomadTypeTokens.labelKicker.copyWith(size: 17, weight: 700, tracking: 0.08),
                          color: const Color(0xFFFFFFFF),
                        ),
                      ),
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

/// Renders the SOS key above every route, sheet and dialog (MaterialApp.builder),
/// top-right, 8 dp below the status bar. Hidden while emergency is open.
/// Announced first by screen readers.
class SosLayer extends StatelessWidget {
  const SosLayer({super.key, required this.controller, required this.child});

  final EmergencyController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final margin = NomadLayout.of(context).screenMargin;
    const hit = NomadSizeTokens.sosKeyHit;
    const visual = NomadSizeTokens.sosKeyVisual;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Stack(
        children: [
          Semantics(sortKey: const OrdinalSortKey(1), child: child),
          ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              if (controller.isOpen) return const SizedBox.shrink();
              return Positioned(
                // Visual top = status bar + 8; the hit area extends 6 dp above it.
                top: mq.padding.top + 8 - (hit.height - visual.height) / 2,
                // Visual right edge sits on the screen margin.
                right: margin - (hit.width - visual.width) / 2,
                child: Semantics(
                  sortKey: const OrdinalSortKey(0),
                  child: SosKey(onPressed: controller.open),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
