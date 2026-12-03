import 'dart:io';

import 'package:flutter/material.dart';

import '../theme/nomad_theme.dart';

class NomadTravelPhoto extends StatelessWidget {
  const NomadTravelPhoto({
    super.key,
    required this.photo,
    required this.height,
    this.width,
    this.radius = 12,
    this.file = '',
  });

  static const transport = 'transport';
  static const stay = 'stay';
  static const landscape = 'landscape';
  static const lisbon = 'lisbon';
  static const porto = 'porto';

  final String photo;

  /// The person's own photo (a JPEG path); [photo] is shown when empty or unreadable.
  final String file;
  final double height;
  final double? width;
  final double radius;

  static String forDestination(String destination) {
    final normalized = destination.toLowerCase();
    if (normalized.contains('lisbon')) return lisbon;
    if (normalized.contains('porto')) return porto;
    return landscape;
  }

  String get _asset => switch (photo) {
    transport => 'assets/travel/transport.jpg',
    stay => 'assets/travel/stay.jpg',
    lisbon => 'assets/travel/lisbon.jpg',
    porto => 'assets/travel/porto.jpg',
    _ => 'assets/travel/landscape.jpg',
  };

  String get _label => switch (photo) {
    transport => 'Airplane in the sky',
    stay => 'Hotel beside a swimming pool',
    lisbon => 'Lisbon tram on a historic street',
    porto => 'Porto riverside at sunset',
    _ => 'Mountain lake and landscape',
  };

  @override
  Widget build(BuildContext context) {
    final asset = _builtIn(context);
    if (file.isEmpty) return asset;
    // Decoded about as wide as the screen, not at the photo's full size.
    final cacheWidth = (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round();
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width,
        height: height,
        child: Image.file(
          File(file),
          fit: BoxFit.cover,
          cacheWidth: cacheWidth > 0 ? cacheWidth : null,
          gaplessPlayback: true,
          semanticLabel: 'Your photo',
          errorBuilder: (_, _, _) => asset,
        ),
      ),
    );
  }

  Widget _builtIn(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: Image.asset(
      _asset,
      package: 'nomad_ui',
      width: width,
      height: height,
      fit: BoxFit.cover,
      semanticLabel: _label,
      errorBuilder: (context, error, stackTrace) => ColoredBox(
        color: context.nomadColors.surfaceSunken,
        child: SizedBox(
          width: width,
          height: height,
          child: Icon(Icons.image_not_supported_outlined, color: context.nomadColors.inkTertiary),
        ),
      ),
    ),
  );
}
