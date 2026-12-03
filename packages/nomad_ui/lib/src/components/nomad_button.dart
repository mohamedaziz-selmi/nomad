import 'package:flutter/material.dart';

import '../icons/nomad_icon.dart';
import '../text/nomad_text.dart';
import '../theme/nomad_theme.dart';
import '../tokens/nomad_tokens.g.dart';
import 'focus_ring.dart';

enum NomadButtonVariant {
  /// `action.primary` — one per view region.
  primary,

  /// `action.secondary`.
  secondary,

  /// No fill, `state.selected.fg` text.
  ghost,

  /// Kit "Remove" only: `signal.sos` text on secondary fill. SOS red is otherwise reserved.
  destructive,
}

/// Buttons (handoff §6). Regular is 48 dp; [compact] is 40 dp visual / 48 dp hit.
///
/// States: pressed = scale 0.98 + 6 % ink overlay (Pack short); focused = 2 dp ring
/// offset 2; disabled (`onPressed == null`) = 40 % opacity; [loading] = 16 dp inline
/// progress replacing the icon, label kept, width locked.
class NomadButton extends StatefulWidget {
  const NomadButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.variant = NomadButtonVariant.primary,
    this.icon,
    this.compact = false,
    this.loading = false,
    this.expand = false,
    this.semanticLabel,
  });

  const NomadButton.secondary({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.compact = false,
    this.loading = false,
    this.expand = false,
    this.semanticLabel,
  }) : variant = NomadButtonVariant.secondary;

  const NomadButton.ghost({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.compact = false,
    this.loading = false,
    this.expand = false,
    this.semanticLabel,
  }) : variant = NomadButtonVariant.ghost;

  final String label;
  final VoidCallback? onPressed;
  final NomadButtonVariant variant;
  final NomadGlyph? icon;
  final bool compact;
  final bool loading;
  final bool expand;
  final String? semanticLabel;

  @override
  State<NomadButton> createState() => _NomadButtonState();
}

class _NomadButtonState extends State<NomadButton> {
  bool _pressed = false;
  bool _focused = false;
  double? _lockedWidth;

  bool get _enabled => widget.onPressed != null && !widget.loading;

  @override
  void didUpdateWidget(NomadButton old) {
    super.didUpdateWidget(old);
    if (widget.loading && !old.loading) {
      final box = context.findRenderObject() as RenderBox?;
      _lockedWidth = box != null && box.hasSize ? box.size.width : null;
    } else if (!widget.loading) {
      _lockedWidth = null;
    }
  }

  void _setPressed(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final motion = context.nomadMotion;
    final (bg, fg) = switch (widget.variant) {
      NomadButtonVariant.primary => (c.actionPrimaryBg, c.actionPrimaryFg),
      NomadButtonVariant.secondary => (c.actionSecondaryBg, c.actionSecondaryFg),
      NomadButtonVariant.ghost => (Colors.transparent, c.stateSelectedFg),
      NomadButtonVariant.destructive => (c.actionSecondaryBg, c.signalSos),
    };
    final visualHeight = widget.compact ? NomadSizeTokens.buttonCompact : NomadSizeTokens.buttonHeight;
    const radius = NomadRadiusTokens.button;

    Widget? leading;
    if (widget.loading) {
      leading = SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: fg));
    } else if (widget.icon != null) {
      leading = NomadIcon(widget.icon!, size: 18, color: fg);
    }

    Widget content = Row(
      mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (leading != null) ...[leading, const SizedBox(width: 8)],
        Flexible(
          child: NomadText(
            widget.label,
            spec: NomadTypeTokens.labelM,
            color: fg,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );

    content = AnimatedContainer(
      duration: motion.packShort,
      constraints: BoxConstraints(minHeight: visualHeight),
      padding: EdgeInsets.symmetric(horizontal: widget.compact ? 14 : 18, vertical: 8),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(radius)),
      foregroundDecoration: BoxDecoration(
        // 6 % ink overlay while pressed.
        color: _pressed ? c.inkPrimary.withValues(alpha: 0.06) : Colors.transparent,
        borderRadius: BorderRadius.circular(radius),
      ),
      // Hug the label unless expanded; centre it within the min height.
      child: Align(widthFactor: widget.expand ? null : 1, child: content),
    );
    // Width held while loading (not animated: unbounded → fixed can't interpolate).
    if (_lockedWidth case final w?) content = SizedBox(width: w, child: content);

    content = FocusRing(visible: _focused, color: c.stateFocusRing, radius: radius, child: content);
    content = AnimatedScale(
      scale: _pressed ? 0.98 : 1,
      duration: motion.packShort,
      curve: Curves.easeOut,
      child: content,
    );

    // Compact buttons keep a 48 dp hit area around the 40 dp visual.
    content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: NomadSizeTokens.minTouch, minWidth: NomadSizeTokens.minTouch),
      child: Center(widthFactor: 1, heightFactor: 1, child: content),
    );

    return Semantics(
      button: true,
      enabled: _enabled,
      label: widget.semanticLabel,
      excludeSemantics: widget.semanticLabel != null,
      child: Opacity(
        opacity: widget.onPressed == null ? 0.4 : 1,
        child: FocusableActionDetector(
          enabled: _enabled,
          mouseCursor: _enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          onShowFocusHighlight: (v) => setState(() => _focused = v),
          actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onPressed?.call())},
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: _enabled ? (_) => _setPressed(true) : null,
            onTapUp: _enabled ? (_) => _setPressed(false) : null,
            onTapCancel: _enabled ? () => _setPressed(false) : null,
            onTap: _enabled ? widget.onPressed : null,
            child: content,
          ),
        ),
      ),
    );
  }
}
