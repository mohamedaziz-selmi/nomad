import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../icons/nomad_icon.dart';
import '../text/nomad_text.dart';
import '../theme/nomad_space.dart';
import '../theme/nomad_theme.dart';
import '../theme/nomad_typography.dart';
import '../tokens/nomad_tokens.g.dart';

/// An app bar action (icon, 48 dp target). At most two per bar.
@immutable
class NomadAppBarAction {
  const NomadAppBarAction({required this.icon, required this.label, required this.onPressed});

  final NomadGlyph icon;
  final String label;
  final VoidCallback onPressed;
}

/// App bar for every module screen (handoff §6): kicker (`mono.kicker`) + title
/// (`display.m`) + optional back + up to 2 trailing actions. Always reserves the
/// SOS corner (top-right 64 × 56 dp). Collapses to a 56 dp single-line bar (`title.l`)
/// on scroll. No art.
///
/// Use inside a [CustomScrollView]:
/// ```dart
/// CustomScrollView(slivers: [NomadSliverAppBar(kicker: 'RESERVATIONS', title: 'Bookings'), ...])
/// ```
class NomadSliverAppBar extends StatelessWidget {
  const NomadSliverAppBar({
    super.key,
    required this.kicker,
    required this.title,
    this.onBack,
    this.backLabel,
    this.actions = const [],
  });

  final String kicker;
  final String title;

  /// Shows a 48 dp back control when set.
  final VoidCallback? onBack;

  /// Text after the back arrow, e.g. "Journey". Defaults to an icon-only back.
  final String? backLabel;
  final List<NomadAppBarAction> actions;

  @override
  Widget build(BuildContext context) {
    assert(actions.length <= 2, 'NomadAppBar allows at most two trailing actions');
    final layout = NomadLayout.of(context);
    final mq = MediaQuery.of(context);
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        // Each trailing action takes 48 dp from the title row: measure what is
        // really left, or a long kicker wraps into a line the bar didn't reserve.
        final titleWidth = math.max(
          0.0,
          constraints.crossAxisExtent - layout.screenMargin - layout.sosReserveWidth - actions.length * 48.0,
        );
        final scaler = mq.textScaler;
        double measure(String text, TextStyle style, double maxScale) {
          final tp = TextPainter(
            text: TextSpan(text: text, style: style),
            textDirection: TextDirection.ltr,
            textScaler: scaler.clamp(maxScaleFactor: maxScale),
          )..layout(maxWidth: titleWidth);
          final h = tp.height;
          tp.dispose();
          return h;
        }

        final type = context.nomadType;
        final kickerH = measure(kicker.toUpperCase(), type.labelKicker, 100);
        final titleH = measure(title, type.displayM, NomadTypeTokens.displayM.maxScale ?? 1.3);
        final expanded = 6 + (onBack != null ? 48.0 : 0) + kickerH + 6 + titleH + 12;
        return SliverPersistentHeader(
          pinned: true,
          delegate: _AppBarDelegate(
            topInset: mq.padding.top,
            expandedBody: math.max(expanded, 56),
            bar: this,
            margin: layout.screenMargin,
            sosReserve: layout.sosReserveWidth,
          ),
        );
      },
    );
  }
}

class _AppBarDelegate extends SliverPersistentHeaderDelegate {
  _AppBarDelegate({
    required this.topInset,
    required this.expandedBody,
    required this.bar,
    required this.margin,
    required this.sosReserve,
  });

  final double topInset;
  final double expandedBody;
  final NomadSliverAppBar bar;
  final double margin;
  final double sosReserve;

  static const double collapsedBody = 56;

  @override
  double get maxExtent => topInset + expandedBody;

  @override
  double get minExtent => topInset + collapsedBody;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final c = context.nomadColors;
    final range = maxExtent - minExtent;
    final t = range <= 0 ? 1.0 : (shrinkOffset / range).clamp(0.0, 1.0);
    final collapsed = t > 0.85;

    final back = bar.onBack == null ? null : _BackButton(onBack: bar.onBack!, label: bar.backLabel, compact: collapsed);
    final actions = [
      for (final a in bar.actions)
        Semantics(
          button: true,
          label: a.label,
          child: InkResponse(
            onTap: a.onPressed,
            radius: 24,
            child: SizedBox.square(
              dimension: 48,
              child: Center(child: NomadIcon(a.icon, size: 22, color: c.inkPrimary)),
            ),
          ),
        ),
    ];

    final Widget content;
    if (collapsed) {
      content = Row(
        children: [
          ?back,
          if (back == null) SizedBox(width: margin),
          Expanded(
            child: Semantics(
              header: true,
              child: NomadText(bar.title, spec: NomadTypeTokens.titleL, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
          ...actions,
        ],
      );
    } else {
      // While shrinking, the expanded layout slides up under a clip instead of squashing.
      content = ClipRect(
        child: OverflowBox(
          alignment: Alignment.bottomLeft,
          minHeight: 0,
          maxHeight: expandedBody,
          child: Padding(
            padding: EdgeInsets.only(left: margin),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                ?back,
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          NomadText(bar.kicker, spec: NomadTypeTokens.labelKicker, color: c.inkTertiary),
                          const SizedBox(height: 6),
                          Semantics(header: true, child: NomadText(bar.title, spec: NomadTypeTokens.displayM)),
                        ],
                      ),
                    ),
                    ...actions,
                  ],
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      );
    }

    return ColoredBox(
      color: collapsed || overlapsContent ? c.surfaceGround : c.surfaceGround.withValues(alpha: 0),
      child: Padding(
        // Reserve the SOS corner: 64 dp hit width + screen margin on the right.
        padding: EdgeInsets.only(top: topInset, right: sosReserve),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: collapsed ? c.lineHairline : Colors.transparent)),
          ),
          child: SizedBox(height: (maxExtent - shrinkOffset).clamp(minExtent, maxExtent) - topInset, child: content),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(_AppBarDelegate old) =>
      old.topInset != topInset ||
      old.expandedBody != expandedBody ||
      old.bar != bar ||
      old.margin != margin ||
      old.sosReserve != sosReserve;

  @override
  OverScrollHeaderStretchConfiguration? get stretchConfiguration => null;
}

class _BackButton extends StatelessWidget {
  const _BackButton({required this.onBack, required this.label, required this.compact});

  final VoidCallback onBack;
  final String? label;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final text = label;
    return Semantics(
      button: true,
      label: text == null ? MaterialLocalizations.of(context).backButtonTooltip : 'Back to $text',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onBack,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (compact) const SizedBox(width: 8),
              NomadIcon(NomadGlyphs.back, size: 20, color: c.stateSelectedFg),
              if (text != null && !compact) ...[
                const SizedBox(width: 4),
                Text(text, style: NomadTypography.styleFor(NomadTypeTokens.labelM, color: c.stateSelectedFg)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
