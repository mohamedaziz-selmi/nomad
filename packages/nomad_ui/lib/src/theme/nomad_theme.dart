import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../tokens/nomad_tokens.g.dart';
import 'nomad_motion.dart';
import 'nomad_space.dart';
import 'nomad_typography.dart';

/// One ThemeData per mode (handoff §5). Switching is instant: pass
/// `themeAnimationDuration: Duration.zero` to MaterialApp.
abstract final class NomadTheme {
  static final ThemeData _dark = _build(Brightness.dark, NomadColors.dark);
  static final ThemeData _light = _build(Brightness.light, NomadColors.light);

  static ThemeData dark() => _dark;
  static ThemeData light() => _light;

  static ThemeData _build(Brightness brightness, NomadColors c) {
    final type = NomadTypography.forColors(c);
    final scheme = ColorScheme(
      brightness: brightness,
      primary: c.actionPrimaryBg,
      onPrimary: c.actionPrimaryFg,
      secondary: c.accentArrow,
      onSecondary: c.surfaceGround,
      tertiary: c.accentNow,
      onTertiary: c.surfaceGround,
      error: c.signalSos,
      onError: c.surfaceCard,
      surface: c.surfaceGround,
      onSurface: c.inkPrimary,
      onSurfaceVariant: c.inkSecondary,
      surfaceContainerLowest: c.surfaceGround,
      surfaceContainerLow: c.surfaceRaised,
      surfaceContainer: c.surfaceRaised,
      surfaceContainerHigh: c.surfaceCard,
      surfaceContainerHighest: c.surfaceSunken,
      outline: c.lineStrong,
      outlineVariant: c.lineHairline,
      scrim: c.scrim,
      shadow: const Color(0xFF000000),
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: c.surfaceGround,
      canvasColor: c.surfaceGround,
      textTheme: type.toTextTheme(),
      // Pressed feedback is scale + overlay (handoff §6), not ink ripples.
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      focusColor: c.stateSelectedBg,
      hoverColor: c.actionSecondaryBg,
      dividerColor: c.lineHairline,
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: c.stateFocusRing,
        selectionColor: c.stateSelectedBg,
        selectionHandleColor: c.stateFocusRing,
      ),
      appBarTheme: AppBarTheme(
        systemOverlayStyle: brightness == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      ),
      extensions: [c, type, NomadMotion.standard, NomadSpace.standard],
    );
  }
}

extension NomadThemeContext on BuildContext {
  NomadColors get nomadColors => Theme.of(this).extension<NomadColors>()!;
  NomadTypography get nomadType => Theme.of(this).extension<NomadTypography>()!;
  NomadSpace get nomadSpace => Theme.of(this).extension<NomadSpace>() ?? NomadSpace.standard;
  NomadMotion get nomadMotion => NomadMotion.of(this);
  NomadLayout get nomadLayout => NomadLayout.of(this);
}

/// The app's live theme mode, published above MaterialApp (NomadApp does this).
///
/// Routes that snapshot the theme when they open (Flutter's modal bottom
/// sheets capture it) wrap their content in [LiveNomadTheme], so switching
/// dark / light applies while they're open.
class NomadThemeModeScope extends InheritedWidget {
  const NomadThemeModeScope({super.key, required this.mode, required super.child});

  final ValueListenable<ThemeMode> mode;

  static ValueListenable<ThemeMode>? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<NomadThemeModeScope>()?.mode;

  @override
  bool updateShouldNotify(NomadThemeModeScope oldWidget) => mode != oldWidget.mode;
}

/// Re-applies the current NOMAD theme below a route that captured an old one.
class LiveNomadTheme extends StatelessWidget {
  const LiveNomadTheme({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mode = NomadThemeModeScope.maybeOf(context);
    if (mode == null) return child;
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: mode,
      builder: (context, m, child) {
        final dark =
            m == ThemeMode.dark ||
            (m == ThemeMode.system && MediaQuery.platformBrightnessOf(context) == Brightness.dark);
        return Theme(data: dark ? NomadTheme.dark() : NomadTheme.light(), child: child!);
      },
      child: child,
    );
  }
}
