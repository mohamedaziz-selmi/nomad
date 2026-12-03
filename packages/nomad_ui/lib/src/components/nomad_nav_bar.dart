import 'package:flutter/material.dart';

import '../theme/nomad_theme.dart';
import '../theme/nomad_typography.dart';
import '../tokens/nomad_tokens.g.dart';

/// One destination in the bar.
@immutable
class NomadNavItem {
  const NomadNavItem({required this.label, required this.shortLabel, required this.icon, this.activeIcon});

  /// Full label; always used for semantics.
  final String label;

  /// ≤ 10 characters, used when the full label can't fit (handoff §2.2).
  final String shortLabel;
  final Widget icon;
  final Widget? activeIcon;
}

/// How a label ends up rendered after the label rule.
@immutable
class NavLabelFit {
  const NavLabelFit(this.text, this.fontSize, {this.ellipsis = false});

  final String text;
  final double fontSize;
  final bool ellipsis;

  @override
  bool operator ==(Object other) =>
      other is NavLabelFit && other.text == text && other.fontSize == fontSize && other.ellipsis == ellipsis;

  @override
  int get hashCode => Object.hash(text, fontSize, ellipsis);

  @override
  String toString() => 'NavLabelFit($text, $fontSize${ellipsis ? ', ellipsis' : ''})';
}

/// Label rule (handoff §2.2): single line. If the label is wider than tab − 8 dp,
/// shrink to 10.5 sp; if still too wide use `shortLabel`; last resort ellipsis.
/// Measured at the active weight so selection never changes the outcome, with
/// the text scale clamped at 1.15×.
NavLabelFit fitNavLabel({
  required String label,
  required String shortLabel,
  required double tabWidth,
  required TextScaler textScaler,
}) {
  const spec = NomadTypeTokens.labelNav;
  final available = tabWidth - 8;
  final scaler = textScaler.clamp(maxScaleFactor: spec.maxScale ?? 1.15);
  bool fits(String text, double size) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: NomadTypography.styleFor(spec.withSize(size), active: true)),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final ok = tp.width <= available;
    tp.dispose();
    return ok;
  }

  final min = spec.minSize ?? 10.5;
  if (fits(label, spec.size)) return NavLabelFit(label, spec.size);
  if (fits(label, min)) return NavLabelFit(label, min);
  if (fits(shortLabel, min)) return NavLabelFit(shortLabel, min);
  return NavLabelFit(shortLabel, min, ellipsis: true);
}

/// Bottom bar (handoff §2.2): 64 dp + gesture inset, `surface.nav`, top hairline.
/// Icon 22 dp above the label; active pill 56 × 32 slides between tabs with the
/// one overshoot the system permits. Fixed order, never hides on scroll.
///
/// [selectedIndex] may be null (e.g. on Me): no tab is marked active.
class NomadNavBar extends StatelessWidget {
  const NomadNavBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    this.leading,
    this.leadingWidth = 64,
  });

  final List<NomadNavItem> items;
  final int? selectedIndex;
  final ValueChanged<int> onSelected;

  /// Docked Kit (handoff §2.3 `dockKit()`): sits flat in the bar, 0 extra height.
  final Widget? leading;
  final double leadingWidth;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final motion = context.nomadMotion;
    final scaler = MediaQuery.textScalerOf(context);
    return Material(
      color: c.surfaceNav,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.lineHairline)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: NomadSizeTokens.navBar,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final lead = leading == null ? 0.0 : leadingWidth;
                  final tabWidth = (constraints.maxWidth - lead) / items.length;
                  final index = selectedIndex;
                  return Stack(
                    children: [
                      AnimatedPositioned(
                        duration: motion.driftShort,
                        curve: motion.navIndicatorCurve,
                        top: 9,
                        left: lead + (index ?? 0) * tabWidth + (tabWidth - NomadSizeTokens.navIndicatorW) / 2,
                        width: NomadSizeTokens.navIndicatorW,
                        height: NomadSizeTokens.navIndicatorH,
                        child: AnimatedOpacity(
                          opacity: index == null ? 0 : 1,
                          duration: motion.reduced ? Duration.zero : const Duration(milliseconds: 200),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: c.navIndicator,
                              borderRadius: BorderRadius.circular(NomadSizeTokens.navIndicatorH / 2),
                            ),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          if (leading != null) SizedBox(width: lead, child: leading),
                          for (var i = 0; i < items.length; i++)
                            SizedBox(
                              width: tabWidth,
                              child: _NavTab(
                                item: items[i],
                                active: i == index,
                                fit: fitNavLabel(
                                  label: items[i].label,
                                  shortLabel: items[i].shortLabel,
                                  tabWidth: tabWidth,
                                  textScaler: scaler,
                                ),
                                onTap: () => onSelected(i),
                                position: i + 1,
                                count: items.length,
                              ),
                            ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavTab extends StatelessWidget {
  const _NavTab({
    required this.item,
    required this.active,
    required this.fit,
    required this.onTap,
    required this.position,
    required this.count,
  });

  final NomadNavItem item;
  final bool active;
  final NavLabelFit fit;
  final VoidCallback onTap;
  final int position;
  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final color = active ? c.navActive : c.inkSecondary;
    final style = NomadTypography.styleFor(
      NomadTypeTokens.labelNav.withSize(fit.fontSize),
      color: color,
      active: active,
    );
    return Semantics(
      button: true,
      selected: active,
      label: '${item.label}, tab $position of $count',
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        containedInkWell: true,
        highlightShape: BoxShape.rectangle,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(2, 13, 2, 0),
          child: Column(
            children: [
              IconTheme(
                data: IconThemeData(color: color, size: 22),
                // Icons don't follow text scale.
                child: active ? (item.activeIcon ?? item.icon) : item.icon,
              ),
              const SizedBox(height: 8),
              MediaQuery.withClampedTextScaling(
                maxScaleFactor: NomadTypeTokens.labelNav.maxScale ?? 1.15,
                child: Text(
                  fit.text,
                  style: style,
                  maxLines: 1,
                  softWrap: false,
                  overflow: fit.ellipsis ? TextOverflow.ellipsis : TextOverflow.clip,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
