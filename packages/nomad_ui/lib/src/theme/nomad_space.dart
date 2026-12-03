import 'package:flutter/material.dart';

import '../tokens/nomad_tokens.g.dart';

/// Spacing, radii and component sizes as a theme extension.
///
/// Values are mode-independent; width-dependent values (margins, path column,
/// hero height) live in [NomadLayout], which reads MediaQuery.
@immutable
class NomadSpace extends ThemeExtension<NomadSpace> {
  const NomadSpace._();

  static const NomadSpace standard = NomadSpace._();

  double get s1 => NomadSpaceTokens.s1;
  double get s2 => NomadSpaceTokens.s2;
  double get s3 => NomadSpaceTokens.s3;
  double get s4 => NomadSpaceTokens.s4;
  double get s5 => NomadSpaceTokens.s5;
  double get s6 => NomadSpaceTokens.s6;
  double get s8 => NomadSpaceTokens.s8;
  double get s10 => NomadSpaceTokens.s10;

  double get radiusChip => NomadRadiusTokens.chip;
  double get radiusButton => NomadRadiusTokens.button;
  double get radiusInput => NomadRadiusTokens.input;
  double get radiusCard => NomadRadiusTokens.card;
  double get radiusFocusCard => NomadRadiusTokens.focusCard;
  double get radiusSheet => NomadRadiusTokens.sheet;

  double get minTouch => NomadSizeTokens.minTouch;
  double get buttonHeight => NomadSizeTokens.buttonHeight;
  double get buttonCompact => NomadSizeTokens.buttonCompact;
  double get inputHeight => NomadSizeTokens.inputHeight;

  @override
  NomadSpace copyWith() => this;

  @override
  NomadSpace lerp(covariant NomadSpace? other, double t) => this;
}

/// Width/height/text-scale dependent layout values (handoff §2.4, §4).
@immutable
class NomadLayout {
  const NomadLayout._({
    required this.compact,
    required this.screenMargin,
    required this.pathColumn,
    required this.heroHeight,
    required this.textScale,
  });

  factory NomadLayout.of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final scale = MediaQuery.textScalerOf(context).scale(100) / 100;
    final compact = size.width < NomadSizeTokens.compactBreakpointWidth;
    final heroHidden = scale >= 1.3 || size.height < 640;
    return NomadLayout._(
      compact: compact,
      screenMargin: compact ? NomadSpaceTokens.screenMarginCompact : NomadSpaceTokens.screenMargin,
      pathColumn: compact ? NomadSizeTokens.pathColumnCompact : NomadSizeTokens.pathColumnRegular,
      heroHeight: heroHidden ? 0 : (compact ? NomadSizeTokens.heroCompact : NomadSizeTokens.heroRegular),
      textScale: scale,
    );
  }

  /// Width < 380 dp.
  final bool compact;
  final double screenMargin;
  final double pathColumn;

  /// 0 when the hero is hidden (text scale ≥ 1.3 or height < 640).
  final double heroHeight;
  final double textScale;

  /// Text scale ≥ 1.3: hero hidden, Kit tag docks, row actions wrap.
  bool get largeText => textScale >= 1.3;

  /// Top-right area every app bar keeps free for the SOS key (64 × 56 dp + margin).
  double get sosReserveWidth => NomadSizeTokens.sosKeyHit.width + screenMargin;
}
