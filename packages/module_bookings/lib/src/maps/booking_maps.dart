import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:nomad_ui/nomad_ui.dart';

/// Map settings shared by every booking map. Tests switch the tiles off (no
/// network) and swap the place search.
abstract final class BookingMaps {
  /// Map tiles (MapTiler, or OpenStreetMap without a key); false in tests.
  static bool showTiles = true;

  /// Place search (MapTiler or Nominatim); replaceable in tests.
  static Future<List<FoundPlace>> Function(String query) search = searchPlaces;

  /// Where a map opens when nothing is placed yet: Tunis.
  static const fallbackCenter = LatLng(36.8065, 10.1815);
}

/// A place found by name.
class FoundPlace {
  const FoundPlace(this.name, this.point);

  final String name;
  final LatLng point;
}

/// What the picker returns: the point, and its name when it came from a search.
class PickedPlace {
  const PickedPlace(this.point, {this.name});

  final LatLng point;
  final String? name;
}

/// A pin on a map.
class MapPin {
  const MapPin(this.point, {required this.label, this.color, this.id});

  final LatLng point;
  final String label;
  final Color? color;

  /// What the pin stands for (e.g. a pack id), for [MapViewerPage.onPinTap].
  final String? id;
}

LatLng? pointOf(double? latitude, double? longitude) =>
    latitude == null || longitude == null ? null : LatLng(latitude, longitude);

/// The first part of a searched place's name ("Tunis, Tunisia" → "Tunis"), for an empty form field.
String placeShortName(String name) => name.split(',').first.trim();

String describePoint(LatLng point) => '${point.latitude.toStringAsFixed(4)}, ${point.longitude.toStringAsFixed(4)}';

/// MapTiler key, built in with `--dart-define-from-file=maptiler_keys.json`
/// (template: nomad_app/maptiler_keys.example.json). Without it the booking
/// maps fall back to OpenStreetMap tiles and Nominatim search.
const mapTilerKey = String.fromEnvironment('MAPTILER_KEY');

/// MapTiler map style for the booking maps (e.g. streets-v2, outdoor-v2, basic-v2, bright-v2).
const mapTilerStyle = String.fromEnvironment('MAPTILER_STYLE', defaultValue: 'streets-v2');

bool get usesMapTiler => mapTilerKey.isNotEmpty;

/// The map tiles: MapTiler when a key is built in, otherwise OpenStreetMap
/// (identified as NOMAD as its tile usage policy asks).
Widget nomadTiles() {
  if (!BookingMaps.showTiles) return const SizedBox.shrink();
  if (usesMapTiler) {
    return TileLayer(
      urlTemplate: 'https://api.maptiler.com/maps/$mapTilerStyle/256/{z}/{x}/{y}{r}.png?key={key}',
      additionalOptions: const {'key': mapTilerKey},
      retinaMode: true,
      maxNativeZoom: 20,
      userAgentPackageName: 'app.nomad.nomad_app',
    );
  }
  return TileLayer(
    urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
    userAgentPackageName: 'app.nomad.nomad_app',
  );
}

/// The credit the tile provider requires on every map.
Widget osmCredit() => RichAttributionWidget(
  showFlutterMapAttribution: false,
  attributions: [
    if (usesMapTiler) const TextSourceAttribution('MapTiler'),
    const TextSourceAttribution('OpenStreetMap contributors'),
  ],
);

/// Finds places by name: MapTiler Geocoding when a key is built in,
/// otherwise OpenStreetMap's Nominatim.
Future<List<FoundPlace>> searchPlaces(String query) =>
    usesMapTiler ? _searchMapTiler(query) : _searchNominatim(query);

/// MapTiler Geocoding: GeoJSON features, `center` is [longitude, latitude].
Future<List<FoundPlace>> _searchMapTiler(String query) async {
  final uri = Uri.https('api.maptiler.com', '/geocoding/${Uri.encodeComponent(query)}.json', {
    'key': mapTilerKey,
    'limit': '6',
    'language': 'en',
  });
  // Same User-Agent as the map tiles, so one MapTiler key restriction covers both.
  final response = await http
      .get(uri, headers: {'User-Agent': 'flutter_map (app.nomad.nomad_app)'})
      .timeout(const Duration(seconds: 12));
  if (response.statusCode != 200) throw Exception('Place search answered ${response.statusCode}');
  return parseMapTilerPlaces(utf8.decode(response.bodyBytes));
}

/// The places in a MapTiler Geocoding answer (GeoJSON).
List<FoundPlace> parseMapTilerPlaces(String json) {
  final body = jsonDecode(json);
  final features = body is Map<String, Object?> ? body['features'] : null;
  return [
    if (features is List<Object?>)
      for (final feature in features)
        if (feature case {
          'place_name': final String name,
          'center': [final num lon, final num lat, ...],
        })
          FoundPlace(name, LatLng(lat.toDouble(), lon.toDouble())),
  ];
}

/// Nominatim's policy allows one search at a time, on demand (no
/// search-as-you-type), with the app named.
Future<List<FoundPlace>> _searchNominatim(String query) async {
  final uri = Uri.https('nominatim.openstreetmap.org', '/search', {'q': query, 'format': 'jsonv2', 'limit': '6'});
  final response = await http
      .get(uri, headers: {'User-Agent': 'NOMAD travel app (app.nomad.nomad_app)', 'Accept-Language': 'en'})
      .timeout(const Duration(seconds: 12));
  if (response.statusCode != 200) throw Exception('Place search answered ${response.statusCode}');
  final rows = jsonDecode(utf8.decode(response.bodyBytes)) as List<Object?>;
  return [
    for (final row in rows)
      if (row case {'display_name': final String name, 'lat': final String lat, 'lon': final String lon})
        FoundPlace(name, LatLng(double.parse(lat), double.parse(lon))),
  ];
}

/// The phone's position, asking for permission if needed. Answers a message
/// when it can't, instead of throwing.
Future<(LatLng?, String?)> currentPosition() async {
  try {
    if (!await Geolocator.isLocationServiceEnabled()) return (null, 'Turn on location services to use your position.');
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied) return (null, 'Location permission was not given.');
    if (permission == LocationPermission.deniedForever) {
      return (null, 'Location is blocked for NOMAD. Allow it in the phone’s settings.');
    }
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 15)),
    );
    return (LatLng(position.latitude, position.longitude), null);
  } on TimeoutException {
    return (null, 'Couldn’t find your position in time. Try again outdoors or pick on the map.');
  } catch (_) {
    return (null, 'Couldn’t read your position. Pick the place on the map instead.');
  }
}

Marker _marker(MapPin pin, Color fallback) => Marker(
  point: pin.point,
  width: 44,
  height: 44,
  alignment: Alignment.topCenter,
  child: Semantics(
    label: pin.label,
    child: Icon(Icons.location_on, size: 44, color: pin.color ?? fallback),
  ),
);

/// A small map that shows pins (and a route between them when [route]).
/// Tapping it opens the full map.
class MapPreview extends StatelessWidget {
  const MapPreview({super.key, required this.pins, this.route = false, this.height = 180, this.title = 'Map'});

  final List<MapPin> pins;
  final bool route;
  final double height;
  final String title;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    if (pins.isEmpty) return const SizedBox.shrink();
    return Semantics(
      button: true,
      label: '$title: open the map',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => MapViewerPage(title: title, pins: pins, route: route),
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            height: height,
            child: AbsorbPointer(
              child: FlutterMap(
                options: _cameraFor(pins, interactive: false),
                children: [
                  nomadTiles(),
                  if (route && pins.length > 1)
                    PolylineLayer(
                      polylines: [
                        Polyline(points: [for (final pin in pins) pin.point], strokeWidth: 3, color: c.accentArrow),
                      ],
                    ),
                  MarkerLayer(markers: [for (final pin in pins) _marker(pin, c.accentArrow)]),
                  osmCredit(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

MapOptions _cameraFor(List<MapPin> pins, {required bool interactive, TapCallback? onTap}) {
  final interaction = InteractionOptions(
    flags: interactive ? InteractiveFlag.all & ~InteractiveFlag.rotate : InteractiveFlag.none,
  );
  if (pins.length > 1) {
    return MapOptions(
      initialCameraFit: CameraFit.coordinates(
        coordinates: [for (final pin in pins) pin.point],
        padding: const EdgeInsets.all(48),
        maxZoom: 14,
      ),
      interactionOptions: interaction,
      onTap: onTap,
    );
  }
  return MapOptions(
    initialCenter: pins.isEmpty ? BookingMaps.fallbackCenter : pins.single.point,
    initialZoom: pins.isEmpty ? 5 : 12,
    interactionOptions: interaction,
    onTap: onTap,
  );
}

/// A full-screen map with pins and a legend; tap a pin to see its name.
class MapViewerPage extends StatelessWidget {
  const MapViewerPage({super.key, required this.title, required this.pins, this.route = false, this.onPinTap});

  final String title;
  final List<MapPin> pins;
  final bool route;

  /// Tapping a pin (e.g. a travel pack); null shows its name.
  final void Function(MapPin pin)? onPinTap;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Material(
      color: c.surfaceGround,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 16, 4),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    icon: const NomadIcon(NomadGlyphs.back),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  Expanded(child: NomadText(title, spec: NomadTypeTokens.titleM)),
                ],
              ),
            ),
            Expanded(
              child: FlutterMap(
                options: _cameraFor(pins, interactive: true),
                children: [
                  nomadTiles(),
                  if (route && pins.length > 1)
                    PolylineLayer(
                      polylines: [
                        Polyline(points: [for (final pin in pins) pin.point], strokeWidth: 4, color: c.accentArrow),
                      ],
                    ),
                  MarkerLayer(
                    markers: [
                      for (final pin in pins)
                        Marker(
                          point: pin.point,
                          width: 48,
                          height: 48,
                          alignment: Alignment.topCenter,
                          child: Builder(
                            builder: (context) => IconButton(
                              padding: EdgeInsets.zero,
                              tooltip: pin.label,
                              icon: Icon(Icons.location_on, size: 44, color: pin.color ?? c.accentArrow),
                              onPressed: () => onPinTap != null
                                  ? onPinTap!(pin)
                                  : ScaffoldMessenger.maybeOf(context)
                                        ?.showSnackBar(SnackBar(content: Text(pin.label))),
                            ),
                          ),
                        ),
                    ],
                  ),
                  osmCredit(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Choose a place: search by name, use the phone's position, or tap the map.
class LocationPickerPage extends StatefulWidget {
  const LocationPickerPage({super.key, required this.title, this.initial, this.initialQuery});

  final String title;
  final LatLng? initial;

  /// Searched when the picker opens (e.g. the city typed in the form).
  final String? initialQuery;

  @override
  State<LocationPickerPage> createState() => _LocationPickerPageState();
}

class _LocationPickerPageState extends State<LocationPickerPage> {
  final _map = MapController();
  late final _query = TextEditingController(text: widget.initialQuery ?? '');
  late LatLng? _point = widget.initial;
  String? _name;
  List<FoundPlace> _results = const [];
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.initial == null && (widget.initialQuery?.trim().isNotEmpty ?? false)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _search());
    }
  }

  @override
  void dispose() {
    _query.dispose();
    _map.dispose();
    super.dispose();
  }

  void _place(LatLng point, {String? name, bool move = true}) {
    setState(() {
      _point = point;
      _name = name;
      _results = const [];
      _message = null;
    });
    if (move) _map.move(point, 13);
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    if (query.length < 2) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final results = await BookingMaps.search(query);
      if (!mounted) return;
      setState(() {
        _results = results;
        if (results.isEmpty) _message = 'No place found for “$query”. Try another name, or tap the map.';
      });
    } catch (_) {
      if (mounted) setState(() => _message = 'Place search is unavailable right now. Tap the map instead.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _useMyPosition() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    final (point, problem) = await currentPosition();
    if (!mounted) return;
    setState(() => _busy = false);
    if (point != null) {
      _place(point, name: 'My position');
    } else {
      setState(() => _message = problem);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final point = _point;
    return Material(
      color: c.surfaceGround,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 16, 0),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    icon: const NomadIcon(NomadGlyphs.back),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  Expanded(child: NomadText(widget.title, spec: NomadTypeTokens.titleM)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: NomadTextField(
                      label: 'Search a place',
                      hint: 'City, address, landmark…',
                      controller: _query,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _search(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  NomadButton.secondary(label: 'Search', compact: true, onPressed: _busy ? null : _search),
                ],
              ),
            ),
            if (_results.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    for (final place in _results)
                      InkWell(
                        onTap: () => _place(place.point, name: place.name),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: NomadText(place.name, spec: NomadTypeTokens.bodyS),
                        ),
                      ),
                  ],
                ),
              ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: NomadText(_message!, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
              ),
            Expanded(
              child: Stack(
                children: [
                  FlutterMap(
                    mapController: _map,
                    options: MapOptions(
                      initialCenter: point ?? BookingMaps.fallbackCenter,
                      initialZoom: point == null ? 5 : 13,
                      interactionOptions: const InteractionOptions(
                        flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                      ),
                      onTap: (_, tapped) => _place(tapped, move: false),
                    ),
                    children: [
                      nomadTiles(),
                      if (point != null)
                        MarkerLayer(markers: [_marker(MapPin(point, label: 'Chosen place'), c.accentArrow)]),
                      osmCredit(),
                    ],
                  ),
                  if (_busy) const LinearProgressIndicator(minHeight: 3),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  NomadText(
                    point == null
                        ? 'Tap the map, search a place, or use your position.'
                        : '${_name ?? 'Chosen place'} · ${describePoint(point)}',
                    spec: NomadTypeTokens.bodyS,
                    color: c.inkSecondary,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: NomadButton.secondary(
                          label: 'Use my position',
                          expand: true,
                          onPressed: _busy ? null : _useMyPosition,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: NomadButton(
                          label: 'Use this place',
                          expand: true,
                          onPressed: point == null
                              ? null
                              : () => Navigator.of(context).pop(PickedPlace(point, name: _name)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A form row: what is placed, a button to choose it on the map, and a preview.
class MapField extends StatelessWidget {
  const MapField({
    super.key,
    required this.label,
    required this.point,
    required this.onPick,
    this.onClear,
    this.enabled = true,
  });

  final String label;
  final LatLng? point;
  final VoidCallback onPick;
  final VoidCallback? onClear;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final point = this.point;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: NomadText(
                point == null ? '$label · not on the map yet' : '$label · ${describePoint(point)}',
                spec: NomadTypeTokens.bodyS,
                color: c.inkSecondary,
              ),
            ),
            NomadButton.secondary(
              label: point == null ? 'Choose on map' : 'Change',
              compact: true,
              onPressed: enabled ? onPick : null,
            ),
            if (point != null && onClear != null && enabled) ...[
              const SizedBox(width: 4),
              NomadButton.ghost(label: 'Remove', compact: true, onPressed: onClear),
            ],
          ],
        ),
        if (point != null) ...[
          const SizedBox(height: 8),
          MapPreview(
            pins: [MapPin(point, label: label)],
            height: 140,
            title: label,
          ),
        ],
      ],
    );
  }
}

/// Opens the picker; null when the person backed out.
Future<PickedPlace?> pickLocation(BuildContext context, {required String title, LatLng? initial, String? query}) =>
    Navigator.of(context).push<PickedPlace>(
      MaterialPageRoute(
        builder: (_) => LocationPickerPage(title: title, initial: initial, initialQuery: query),
      ),
    );
