import 'package:flutter/foundation.dart';

/// Which bundled family a style uses (handoff tokens: typography.families).
enum NomadFontRole {
  /// Bricolage Grotesque (variable: wght, wdth, opsz).
  display,

  /// Geist (variable: wght).
  ui,

  /// Geist Mono (variable: wght).
  data,
}

/// One entry of the frozen type scale, exactly as the token file states it.
@immutable
class NomadTypeSpec {
  const NomadTypeSpec({
    required this.family,
    required this.size,
    required this.height,
    required this.weight,
    this.activeWeight,
    this.wdth,
    this.tracking = 0,
    this.uppercase = false,
    this.maxScale,
    this.minSize,
  });

  final NomadFontRole family;

  /// Logical pixels (sp before text scaling).
  final double size;

  /// Line height as a multiple of [size].
  final double height;

  /// 100–900, applied through the `wght` axis.
  final int weight;

  /// Weight for the selected state (nav labels).
  final int? activeWeight;

  /// Width axis for display styles (`FontVariation('wdth', …)`).
  final double? wdth;

  /// Letter spacing in em.
  final double tracking;

  /// Render in capitals (mono kickers / micro labels).
  final bool uppercase;

  /// Maximum text scale factor this style follows.
  final double? maxScale;

  /// Smallest size the style may shrink to (nav label rule).
  final double? minSize;

  /// Same style at another size (e.g. the nav label rule's 10.5 sp step).
  NomadTypeSpec withSize(double size) => copyWith(size: size);

  NomadTypeSpec copyWith({double? size, double? height, int? weight, double? tracking, double? maxScale}) =>
      NomadTypeSpec(
        family: family,
        size: size ?? this.size,
        height: height ?? this.height,
        weight: weight ?? this.weight,
        activeWeight: activeWeight,
        wdth: wdth,
        tracking: tracking ?? this.tracking,
        uppercase: uppercase,
        maxScale: maxScale ?? this.maxScale,
        minSize: minSize,
      );
}
