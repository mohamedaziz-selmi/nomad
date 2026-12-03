import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../tokens/nomad_tokens.g.dart';
import 'type_spec.dart';

/// Bundled typefaces (declared in nomad_ui's pubspec), one job each:
///
/// * display — Barlow Condensed: titles, city names and the small upper-case
///   labels. Drawn from highway and rail signage; reads like a departures board.
/// * ui — Atkinson Hyperlegible Next: everything read or tapped. Made by the
///   Braille Institute for low-vision readers; holds up on the medical and
///   emergency screens.
/// * data — Atkinson Hyperlegible Mono: booking references, times,
///   coordinates. 0/O and 1/l/I never get confused.
abstract final class NomadFonts {
  static const String package = 'nomad_ui';

  static String family(NomadFontRole role) => switch (role) {
    NomadFontRole.display => 'BarlowCondensed',
    NomadFontRole.ui => 'AtkinsonHyperlegibleNext',
    NomadFontRole.data => 'AtkinsonHyperlegibleMono',
  };

  /// Variable fonts take their weight from the `wght` axis.
  static bool isVariable(NomadFontRole role) => role != NomadFontRole.display;

  static bool _licensed = false;

  /// Adds the fonts' OFL licences to the app's licence page. Call once at start-up.
  static void registerLicenses() {
    if (_licensed) return;
    _licensed = true;
    LicenseRegistry.addLicense(() async* {
      for (final (name, file) in const [
        ('Barlow Condensed', 'Barlow-OFL.txt'),
        ('Atkinson Hyperlegible Next', 'AtkinsonNext-OFL.txt'),
        ('Atkinson Hyperlegible Mono', 'AtkinsonMono-OFL.txt'),
      ]) {
        yield LicenseEntryWithLineBreaks([
          name,
        ], await rootBundle.loadString('packages/nomad_ui/assets/fonts/licenses/$file'));
      }
    });
  }
}

/// Builds Flutter [TextStyle]s from the type tokens.
///
/// Weight is set on [TextStyle.fontWeight] (font matching) and, for the
/// variable families, on the `wght` axis. The display family uses tabular
/// figures so times and countdowns don't jitter as digits change.
@immutable
class NomadTypography extends ThemeExtension<NomadTypography> {
  const NomadTypography._(this._color);

  factory NomadTypography.forColors(NomadColors colors) => NomadTypography._(colors.inkPrimary);

  final Color _color;

  static TextStyle styleFor(NomadTypeSpec spec, {Color? color, bool active = false}) {
    final weight = active ? (spec.activeWeight ?? spec.weight) : spec.weight;
    return TextStyle(
      package: NomadFonts.package,
      fontFamily: NomadFonts.family(spec.family),
      fontSize: spec.size,
      height: spec.height,
      leadingDistribution: TextLeadingDistribution.even,
      fontWeight: FontWeight.values[(weight ~/ 100).clamp(1, 9) - 1],
      fontVariations: NomadFonts.isVariable(spec.family) ? [FontVariation.weight(weight.toDouble())] : null,
      fontFeatures: spec.family == NomadFontRole.display ? const [FontFeature.tabularFigures()] : null,
      letterSpacing: spec.tracking * spec.size,
      color: color,
      textBaseline: TextBaseline.alphabetic,
      decoration: TextDecoration.none,
    );
  }

  TextStyle _s(NomadTypeSpec spec) => styleFor(spec, color: _color);

  TextStyle get displayL => _s(NomadTypeTokens.displayL);
  TextStyle get displayM => _s(NomadTypeTokens.displayM);
  TextStyle get displayS => _s(NomadTypeTokens.displayS);
  TextStyle get titleL => _s(NomadTypeTokens.titleL);
  TextStyle get titleM => _s(NomadTypeTokens.titleM);
  TextStyle get bodyM => _s(NomadTypeTokens.bodyM);
  TextStyle get bodyS => _s(NomadTypeTokens.bodyS);
  TextStyle get labelM => _s(NomadTypeTokens.labelM);
  TextStyle get labelNav => _s(NomadTypeTokens.labelNav);
  TextStyle get monoM => _s(NomadTypeTokens.monoM);
  TextStyle get labelKicker => _s(NomadTypeTokens.labelKicker);
  TextStyle get labelMicro => _s(NomadTypeTokens.labelMicro);

  /// Maps the scale onto Material's TextTheme so stock widgets pick up the fonts.
  TextTheme toTextTheme() => TextTheme(
    displayLarge: displayL,
    displayMedium: displayM,
    displaySmall: displayS,
    headlineLarge: displayM,
    headlineMedium: displayS,
    headlineSmall: titleL,
    titleLarge: titleL,
    titleMedium: titleM,
    titleSmall: labelM,
    bodyLarge: bodyM,
    bodyMedium: bodyM,
    bodySmall: bodyS,
    labelLarge: labelM,
    labelMedium: labelNav,
    labelSmall: labelMicro,
  ).apply(bodyColor: _color, displayColor: _color);

  @override
  NomadTypography copyWith({Color? color}) => NomadTypography._(color ?? _color);

  @override
  NomadTypography lerp(covariant NomadTypography? other, double t) =>
      other == null ? this : NomadTypography._(Color.lerp(_color, other._color, t)!);
}
