import 'package:flutter/widgets.dart';

/// A hero image and where to crop it (handoff §10 asset manifest).
///
/// Images are WebP, ≤ 1080 px wide, ≤ 250 KB, bundled in nomad_ui. They are
/// shown `BoxFit.fitWidth`; [cropY] (0–1) picks the vertical window, like CSS
/// `background-position-y` in %.
@immutable
class HeroArt {
  const HeroArt(this.name, this.cropY);

  final String name;
  final double cropY;

  String get assetPath => 'assets/art/$name.webp';

  /// Decode at display size (handoff P3 performance note).
  ImageProvider provider({int? cacheWidth}) {
    final ImageProvider p = AssetImage(assetPath, package: 'nomad_ui');
    return cacheWidth == null ? p : ResizeImage(p, width: cacheWidth, policy: ResizeImagePolicy.fit);
  }

  Alignment get alignment => Alignment(0, cropY * 2 - 1);

  @override
  bool operator ==(Object other) => other is HeroArt && other.name == name && other.cropY == cropY;

  @override
  int get hashCode => Object.hash(name, cropY);
}

/// Hero art per journey state × theme (handoff §10).
///
/// Crop values follow the manifest's "y ≈" except where it hid the subject at
/// one of the two hero sizes (checked at 430 × 260 and 360 × 168 with the
/// scrim and the 60 dp fade): preparing-light 55 → 66 %, preparing-dark
/// 46 → 52 %, first-launch-dark 0 → 40 % (at 0 % the iceberg is out of frame).
abstract final class NomadArt {
  static const travellingDark = HeroArt('appa-moon-flight', 0.27);
  static const travellingLight = HeroArt('aang-katara-sky', 0.20);
  static const preparingDark = HeroArt('appa-moon-ice', 0.52);
  static const preparingLight = HeroArt('aang-katara-sky', 0.66);
  static const restNight = HeroArt('appa-rest-night', 0.54);
  static const restDay = HeroArt('appa-rest-day', 0.57);
  static const icebergDark = HeroArt('aang-iceberg', 0.40);

  /// Appa over the temple valley (800 px source: fine up to half-screen heroes).
  static const valleyLight = HeroArt('appa-valley', 0.50);
  static const completed = HeroArt('appa-sunset-tall', 0.15);
}
