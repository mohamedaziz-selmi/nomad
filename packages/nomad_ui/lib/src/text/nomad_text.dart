import 'package:flutter/widgets.dart';

import '../theme/nomad_theme.dart';
import '../theme/nomad_typography.dart';
import '../theme/type_spec.dart';

/// Text in a token style, honouring the parts TextStyle can't express:
/// upper-casing (mono kickers) and the per-style text-scale cap (`maxScale`).
///
/// Colour defaults to `ink.primary`.
class NomadText extends StatelessWidget {
  const NomadText(
    this.data, {
    super.key,
    required this.spec,
    this.color,
    this.maxLines,
    this.overflow,
    this.textAlign,
    this.semanticsLabel,
    this.active = false,
    this.decoration,
  });

  final String data;
  final NomadTypeSpec spec;
  final Color? color;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;
  final String? semanticsLabel;
  final TextDecoration? decoration;

  /// Use the spec's activeWeight (nav labels).
  final bool active;

  @override
  Widget build(BuildContext context) {
    var style = NomadTypography.styleFor(spec, color: color ?? context.nomadColors.inkPrimary, active: active);
    if (decoration != null) style = style.copyWith(decoration: decoration, decorationColor: style.color);
    final text = Text(
      spec.uppercase ? data.toUpperCase() : data,
      style: style,
      maxLines: maxLines,
      overflow: overflow,
      textAlign: textAlign,
      // Screen readers get the sentence-case text, not the shouted one.
      semanticsLabel: semanticsLabel ?? (spec.uppercase ? data : null),
    );
    final cap = spec.maxScale;
    if (cap == null) return text;
    return MediaQuery.withClampedTextScaling(maxScaleFactor: cap, child: text);
  }
}
