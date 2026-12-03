import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

abstract final class BookingPhotos {
  static const transport = NomadTravelPhoto.transport;
  static const stay = NomadTravelPhoto.stay;
  static const landscape = NomadTravelPhoto.landscape;
  static const lisbon = NomadTravelPhoto.lisbon;
  static const porto = NomadTravelPhoto.porto;

  static const choices = <String, String>{lisbon: 'Lisbon', porto: 'Porto', landscape: 'Nature'};

  static String forDestination(String destination) => NomadTravelPhoto.forDestination(destination);

  static String forPack(TravelPack pack) {
    if (choices.containsKey(pack.imageAsset)) return pack.imageAsset;
    return forDestination(pack.destination);
  }
}

/// A built-in travel photo, or the person's own [file] when one was added.
class BookingPhoto extends StatelessWidget {
  const BookingPhoto({
    super.key,
    required this.photo,
    required this.height,
    this.width,
    this.radius = 12,
    this.file = '',
    this.bytes,
  });

  /// The built-in photo, also shown if [file] can't be read.
  final String photo;

  /// A kept photo's path (`photoPath`); empty for none.
  final String file;

  /// A photo just picked and not saved yet; wins over [file].
  final Uint8List? bytes;
  final double height;
  final double? width;
  final double radius;

  @override
  Widget build(BuildContext context) {
    if (bytes == null) {
      return NomadTravelPhoto(photo: photo, file: file, height: height, width: width, radius: radius);
    }
    // Decoded about as wide as the screen, not at the photo's full size.
    final cacheWidth = (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round();
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        height: height,
        width: width,
        child: Image.memory(
          bytes!,
          fit: BoxFit.cover,
          cacheWidth: cacheWidth > 0 ? cacheWidth : null,
          gaplessPlayback: true,
          semanticLabel: 'Your photo',
        ),
      ),
    );
  }
}

/// Where booking photos come from: the camera app or the gallery.
abstract interface class BookingPhotoSource {
  /// An upright JPEG, or null if the person cancelled.
  Future<Uint8List?> take();
  Future<Uint8List?> choose();
}

/// Android's camera app and photo picker (`nomad/photos`, `PhotoPicker.kt`).
class DeviceBookingPhotos implements BookingPhotoSource {
  const DeviceBookingPhotos();

  static const _channel = MethodChannel('nomad/photos');

  @override
  Future<Uint8List?> take() => _channel.invokeMethod<Uint8List>('take');

  @override
  Future<Uint8List?> choose() => _channel.invokeMethod<Uint8List>('choose');
}

/// A form's photo: the saved one ([path]), one just [picked], or the built-in
/// [fallback]. Taking, choosing or removing is reported to the form, which
/// keeps the photo when it saves.
class BookingPhotoField extends StatefulWidget {
  const BookingPhotoField({
    super.key,
    required this.fallback,
    required this.path,
    required this.picked,
    required this.onPicked,
    required this.onRemove,
    this.label = 'Photo',
    this.source = const DeviceBookingPhotos(),
  });

  final String label;
  final String fallback;
  final String path;
  final Uint8List? picked;
  final ValueChanged<Uint8List> onPicked;
  final VoidCallback onRemove;
  final BookingPhotoSource source;

  @override
  State<BookingPhotoField> createState() => _BookingPhotoFieldState();
}

class _BookingPhotoFieldState extends State<BookingPhotoField> {
  bool _busy = false;
  String? _problem;

  bool get _hasPhoto => widget.picked != null || widget.path.isNotEmpty;

  Future<void> _get(Future<Uint8List?> Function() from) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    Uint8List? photo;
    String? problem;
    try {
      photo = await from();
    } on PlatformException catch (e) {
      problem = e.message ?? 'The camera or gallery could not be opened.';
    } on MissingPluginException {
      problem = 'Adding photos isn’t available on this device.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _problem = problem;
    });
    if (photo != null && photo.isNotEmpty) widget.onPicked(photo);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NomadText(widget.label, spec: NomadTypeTokens.bodyS),
        const SizedBox(height: 8),
        BookingPhoto(
          photo: widget.fallback,
          file: widget.path,
          bytes: widget.picked,
          height: 160,
          width: double.infinity,
        ),
        if (!_hasPhoto) ...[
          const SizedBox(height: 6),
          NomadText(
            'A default photo is shown until you add your own.',
            spec: NomadTypeTokens.labelMicro,
            color: c.inkTertiary,
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            NomadButton.secondary(
              label: 'Take photo',
              compact: true,
              onPressed: _busy ? null : () => _get(widget.source.take),
            ),
            NomadButton.secondary(
              label: _hasPhoto ? 'Change photo' : 'Choose photo',
              compact: true,
              onPressed: _busy ? null : () => _get(widget.source.choose),
            ),
            if (_hasPhoto)
              NomadButton.secondary(label: 'Remove photo', compact: true, onPressed: _busy ? null : widget.onRemove),
          ],
        ),
        if (_problem != null) ...[
          const SizedBox(height: 6),
          NomadText(_problem!, spec: NomadTypeTokens.bodyS, color: c.signalSos),
        ],
      ],
    );
  }
}
