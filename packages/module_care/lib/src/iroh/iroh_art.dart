import 'package:flutter/widgets.dart';

/// Uncle Iroh's pictures, one per moment of a conversation (module art stays
/// in its package, handoff §9). Fan art and show stills: fine for the course
/// prototype; credits and licensing in the README.
enum IrohArt {
  /// Flat Iroh holding a lantern on deep green. Talking, dark theme.
  lantern('iroh-lantern', Alignment(0, -0.6)),

  /// Flat Iroh on warm yellow, same style as [lantern]. Talking, light theme.
  warm('iroh-warm', Alignment(0, 0.45)),

  /// In the tea fields of Ba Sing Se. Care's entry card.
  teaFields('iroh-tea-fields', Alignment.topCenter),

  /// Smiling, from the show. Small avatar when the big art is hidden.
  smile('iroh-smile', Alignment.center),

  /// Meditating over a cup. The breathing exercise.
  meditate('iroh-meditate', Alignment(0, -0.1)),

  /// Holding a steaming cup. The medicines check-in.
  tea('iroh-tea', Alignment(0, -0.35)),

  /// Tea and cake. Saying goodbye.
  teaCake('iroh-tea-cake', Alignment.bottomCenter, whole: true);

  const IrohArt(this.file, this.alignment, {this.whole = false});

  final String file;
  final Alignment alignment;

  /// Shown whole (tall flat art whose point is at the bottom: the cake), on
  /// its own background colour, instead of cropped to fill.
  final bool whole;

  ImageProvider provider({int? cacheWidth}) {
    final image = AssetImage('assets/iroh/$file.webp', package: 'module_care');
    return cacheWidth == null ? image : ResizeImage(image, width: cacheWidth, allowUpscaling: false);
  }

  /// The talking portrait for the current theme.
  static IrohArt talking(Brightness b) => b == Brightness.dark ? lantern : warm;
}
