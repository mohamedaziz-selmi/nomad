import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

/// Fixed, theme-independent styling for the emergency screens (Still).
abstract final class Em {
  static const ground = NomadEmergencyColors.ground;
  static const ink = NomadEmergencyColors.ink;
  static const muted = NomadEmergencyColors.inkMuted;
  static const line = NomadEmergencyColors.line;
  static const call = NomadEmergencyColors.callBg;
  static const callInk = NomadEmergencyColors.callFg;
  static const card = NomadEmergencyColors.cardBg;
  static const cardInk = NomadEmergencyColors.cardFg;
  static const stale = NomadEmergencyColors.stale;

  /// "Current" uses the dark meadow so it reads as live on the black ground.
  static final live = NomadColors.dark.accentMeadow;

  static TextStyle label(Color color) =>
      NomadTypography.styleFor(NomadTypeTokens.labelMicro.copyWith(maxScale: 1.6), color: color);
  static TextStyle body(Color color, {double size = 13.5, int weight = 400}) => NomadTypography.styleFor(
    NomadTypeTokens.bodyM.copyWith(size: size, weight: weight),
    color: color,
  );
  static TextStyle strong(Color color, {double size = 15}) =>
      NomadTypography.styleFor(NomadTypeTokens.titleM.copyWith(size: size), color: color);
  static TextStyle callTitle = NomadTypography.styleFor(
    NomadTypeTokens.titleL.copyWith(size: 24, weight: 700, height: 1.1),
    color: callInk,
  );
  static TextStyle mono(Color color, {double size = 16}) =>
      NomadTypography.styleFor(NomadTypeTokens.monoM.copyWith(size: size, weight: 600), color: color);
}

enum EmButtonStyle { call, light, outline, dark, subtle }

/// Emergency buttons: 48 dp minimum target, no motion, no ripple.
class EmButton extends StatelessWidget {
  const EmButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.style = EmButtonStyle.light,
    this.expand = false,
    this.minHeight = 48,
    this.child,
  });

  final String label;
  final VoidCallback onPressed;
  final EmButtonStyle style;
  final bool expand;
  final double minHeight;

  /// Custom content (the call button's two lines). [label] stays the semantics label.
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final (bg, fg, border) = switch (style) {
      EmButtonStyle.call => (Em.call, Em.callInk, null),
      EmButtonStyle.light => (Em.card, Em.cardInk, null),
      EmButtonStyle.outline => (const Color(0x00000000), Em.ink, Em.line),
      EmButtonStyle.dark => (Em.cardInk, Em.card, null),
      EmButtonStyle.subtle => (const Color(0x1FFFFFFF), Em.ink, null),
    };
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(style == EmButtonStyle.call ? 18 : 12),
          side: border == null ? BorderSide.none : BorderSide(color: border, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          splashFactory: NoSplash.splashFactory,
          highlightColor: fg.withValues(alpha: 0.08),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight, minWidth: 48),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: style == EmButtonStyle.call ? 18 : 14, vertical: 10),
              child: Align(
                alignment: style == EmButtonStyle.call ? Alignment.centerLeft : Alignment.center,
                widthFactor: expand ? null : 1,
                heightFactor: 1,
                child: child ?? Text(label, style: Em.body(fg, size: 14, weight: 600), textAlign: TextAlign.center),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Outlined section on the black ground.
class EmSection extends StatelessWidget {
  const EmSection({super.key, required this.child, this.borderColor = Em.line, this.fill});

  final Widget child;
  final Color borderColor;
  final Color? fill;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(18),
        border: fill == null ? Border.all(color: borderColor) : null,
      ),
      child: Padding(padding: const EdgeInsets.fromLTRB(16, 13, 14, 13), child: child),
    );
  }
}
