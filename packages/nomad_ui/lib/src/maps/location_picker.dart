import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:geolocator/geolocator.dart';
import 'package:nomad_ui/nomad_ui.dart';

/// A place chosen on the map: real coordinates and, when known, its address.
class PickedLocation {
  const PickedLocation(this.point, this.label, {this.address});
  final LatLng point;

  /// A short name to save ("Bab Bhar, Sfax Medina, Sfax").
  final String label;

  /// The full address the search returned, shown to tell places apart.
  final String? address;
}

/// Why a place search failed. Nothing is made up instead.
class PlaceSearchException implements Exception {
  const PlaceSearchException(this.message);
  final String message;
  @override
  String toString() => message;
}

const _offline = PlaceSearchException('Searching places needs an internet connection.');
const _slow = PlaceSearchException('The place search took too long. Try again in a moment.');
const _down = PlaceSearchException('The place search is unavailable right now. Try again later.');

/// OpenStreetMap tiles and attribution, shared by the travel maps.
class NomadMapTiles {
  static const fallbackCenter = LatLng(36.8065, 10.1815);
  static const internetNotice =
      'The map needs an internet connection. Without one it stays blank; the list still works.';
  static Widget tiles() => TileLayer(
    urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
    userAgentPackageName: 'app.nomad.nomad_app',
  );
  static Widget attribution() => const RichAttributionWidget(
    showFlutterMapAttribution: false,
    attributions: [TextSourceAttribution('OpenStreetMap contributors')],
  );
}

/// The phone's position, or a reason it couldn't be read.
Future<(LatLng?, String?)> currentDevicePosition() async {
  try {
    if (!await Geolocator.isLocationServiceEnabled()) return (null, 'Turn on location services to use your position.');
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied) return (null, 'Location permission was not given.');
    if (permission == LocationPermission.deniedForever) {
      return (null, 'Location is blocked for NOMAD. Allow it in settings.');
    }
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 15)),
    );
    return (LatLng(position.latitude, position.longitude), null);
  } on TimeoutException {
    return (null, 'Couldn’t find your position in time. Try again outdoors.');
  } catch (_) {
    return (null, 'Couldn’t read your position.');
  }
}

/// Places by name (Nominatim, OpenStreetMap's free geocoder). Needs internet.
class PlaceSearch {
  PlaceSearch({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;

  /// The first three parts of a geocoder address, without postcodes:
  /// "Bab Bhar, Sfax Medina, Sfax Governorate, 3065, Tunisia" → "Bab Bhar, Sfax Medina, Sfax Governorate".
  static String shortName(String address) {
    final parts = [
      for (final p in address.split(','))
        if (p.trim().isNotEmpty && !RegExp(r'^[0-9][0-9 -]*$').hasMatch(p.trim())) p.trim(),
    ];
    return parts.isEmpty ? address.trim() : parts.take(3).join(', ');
  }

  /// Names come in [language] when OpenStreetMap has them (the app is in English).
  Future<List<PickedLocation>> search(String query, {String language = 'en'}) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
      'q': q,
      'format': 'jsonv2',
      'limit': '6',
      'accept-language': language,
    });
    try {
      final response = await _client
          .get(uri, headers: const {'User-Agent': 'NOMAD travel app (app.nomad.nomad_app)'})
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) throw _down;
      final decoded = jsonDecode(response.body);
      if (decoded is! List) throw _down;
      return [
        for (final r in decoded)
          if (r is Map && double.tryParse('${r['lat']}') != null && double.tryParse('${r['lon']}') != null)
            PickedLocation(
              LatLng(double.parse('${r['lat']}'), double.parse('${r['lon']}')),
              shortName('${r['display_name'] ?? q}'),
              address: r['display_name'] == null ? null : '${r['display_name']}',
            ),
      ];
    } on TimeoutException {
      throw _slow;
    } on http.ClientException {
      throw _offline;
    } on FormatException {
      throw _down;
    }
  }
}

/// Pick a point: search a place, tap the map, or use your position. Nothing
/// is pre-placed; "Use this point" stays off until a real point is chosen.
class MapLocationPicker extends StatefulWidget {
  const MapLocationPicker({super.key, this.initial, this.title = 'Choose a place', this.search});
  final LatLng? initial;
  final String title;
  final PlaceSearch? search;
  @override
  State<MapLocationPicker> createState() => _MapLocationPickerState();
}

class _MapLocationPickerState extends State<MapLocationPicker> {
  final _map = MapController();
  final _query = TextEditingController();
  late LatLng? picked = widget.initial;
  String label = '';
  List<PickedLocation> results = const [];
  String? message;
  bool busy = false;
  bool _ready = false;

  @override
  void dispose() {
    _map.dispose();
    _query.dispose();
    super.dispose();
  }

  void _move(LatLng p, double zoom) {
    if (_ready) _map.move(p, zoom);
  }

  Future<void> _search() async {
    setState(() {
      busy = true;
      message = null;
      results = const [];
    });
    try {
      final found = await (widget.search ?? PlaceSearch()).search(_query.text);
      if (!mounted) return;
      setState(() {
        results = found;
        if (found.isEmpty) message = 'No place matches “${_query.text.trim()}”.';
      });
    } on PlaceSearchException catch (e) {
      if (mounted) setState(() => message = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _here() async {
    setState(() => busy = true);
    final (position, problem) = await currentDevicePosition();
    if (!mounted) return;
    setState(() {
      busy = false;
      message = problem;
      if (position != null) {
        picked = position;
        label = 'My position';
      }
    });
    if (position != null) _move(position, 16);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final start = picked ?? NomadMapTiles.fallbackCenter;
    return Scaffold(
      backgroundColor: c.surfaceGround,
      appBar: AppBar(
        backgroundColor: c.surfaceGround,
        title: Text(widget.title),
        actions: [SizedBox(width: NomadLayout.of(context).sosReserveWidth)],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _query,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _search(),
                    decoration: const InputDecoration(
                      labelText: 'Search a place (needs internet)',
                      hintText: 'e.g. Place de la Kasbah, Tunis',
                    ),
                  ),
                ),
                IconButton(tooltip: 'Search', onPressed: busy ? null : _search, icon: const Icon(Icons.search)),
                IconButton(
                  tooltip: 'Use my location',
                  onPressed: busy ? null : _here,
                  icon: const Icon(Icons.my_location),
                ),
              ],
            ),
          ),
          if (busy) const LinearProgressIndicator(),
          if (message != null) Padding(padding: const EdgeInsets.all(8), child: NomadNotice(message!, problem: true)),
          if (results.isNotEmpty)
            SizedBox(
              height: 150,
              child: ListView(
                children: [
                  for (final r in results)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.place_outlined),
                      title: Text(r.label, maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: r.address == null || r.address == r.label
                          ? null
                          : Text(r.address!, maxLines: 1, overflow: TextOverflow.ellipsis),
                      onTap: () {
                        setState(() {
                          picked = r.point;
                          label = r.label;
                          results = const [];
                        });
                        _move(r.point, 16);
                      },
                    ),
                ],
              ),
            ),
          Expanded(
            child: FlutterMap(
              mapController: _map,
              options: MapOptions(
                initialCenter: start,
                initialZoom: picked == null ? 5 : 15,
                onMapReady: () => _ready = true,
                onTap: (_, point) => setState(() {
                  picked = point;
                  label = '';
                }),
                interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
              ),
              children: [
                NomadMapTiles.tiles(),
                if (picked != null)
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: picked!,
                        width: 48,
                        height: 48,
                        child: Icon(Icons.flag, color: c.accentArrow, size: 40),
                      ),
                    ],
                  ),
                NomadMapTiles.attribution(),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NomadText(
                  picked == null
                      ? 'Tap the map, search a place or use your location. ${NomadMapTiles.internetNotice}'
                      : '${picked!.latitude.toStringAsFixed(5)}, ${picked!.longitude.toStringAsFixed(5)}${label.isEmpty ? '' : '\n$label'}',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkSecondary,
                ),
                const SizedBox(height: 8),
                NomadButton(
                  label: 'Use this point',
                  expand: true,
                  onPressed: picked == null ? null : () => Navigator.pop(context, PickedLocation(picked!, label)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens the phone's maps app on a point (directions, street view…).
/// False when no maps app could open it.
Future<bool> openInMapsApp(LatLng point, String label) async {
  final name = label.replaceAll(RegExp(r'[()]'), ' ').trim();
  try {
    return await const MethodChannel('nomad/device').invokeMethod<bool>('maps', {
          'query': '${point.latitude},${point.longitude}${name.isEmpty ? '' : '($name)'}',
        }) ??
        false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// A place in a sheet: a small map with its pin, details, and a button that
/// hands it to the maps app for directions.
Future<void> showPlaceSheet(
  BuildContext context, {
  required String title,
  required LatLng point,
  String kind = '',
  String details = '',
  // An extra action under "Open in maps app" (e.g. save the place); the sheet closes first.
  String? actionLabel,
  VoidCallback? onAction,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (sheet) {
    final c = sheet.nomadColors;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (kind.isNotEmpty) NomadText(kind, spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
            NomadText(title, spec: NomadTypeTokens.titleL),
            if (details.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              NomadText(details.trim(), spec: NomadTypeTokens.bodyM),
            ],
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                height: 180,
                child: FlutterMap(
                  options: MapOptions(
                    initialCenter: point,
                    initialZoom: 15,
                    interactionOptions: const InteractionOptions(
                      flags: InteractiveFlag.pinchZoom | InteractiveFlag.drag,
                    ),
                  ),
                  children: [
                    NomadMapTiles.tiles(),
                    MarkerLayer(
                      markers: [
                        Marker(
                          point: point,
                          width: 40,
                          height: 40,
                          child: Icon(Icons.place, color: c.accentArrow, size: 36),
                        ),
                      ],
                    ),
                    NomadMapTiles.attribution(),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            NomadText(
              '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}',
              spec: NomadTypeTokens.bodyS,
              color: c.inkSecondary,
            ),
            const SizedBox(height: 12),
            NomadButton(
              label: 'Open in maps app',
              expand: true,
              onPressed: () async {
                final ok = await openInMapsApp(point, title);
                if (!ok && sheet.mounted) {
                  ScaffoldMessenger.maybeOf(sheet)
                      ?.showSnackBar(const SnackBar(content: Text('No maps app could open this place.')));
                }
              },
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 8),
              NomadButton.secondary(
                label: actionLabel,
                expand: true,
                onPressed: () {
                  Navigator.of(sheet).pop();
                  onAction();
                },
              ),
            ],
          ],
        ),
      ),
    );
  },
);
