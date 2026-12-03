import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'models.dart';

/// Events & Activities' own map setup (not shared with any other module).
///
/// The chosen provider is OpenFreeMap ([openFreeMapStyle]), which serves
/// vector tiles; `flutter_map` alone draws raster tiles, so rendering it
/// needs a vector-tile layer package that can't be fetched on this machine
/// yet (no `flutter pub get`). The map keeps its existing raster source until
/// then, and switching only touches this class.
abstract final class EventsMapConfig {
  static const openFreeMapStyle = 'https://tiles.openfreemap.org/styles/liberty';
  static const rasterTiles = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  static const attribution = '© OpenStreetMap contributors';
  static const internetNotice = 'The map needs an internet connection. Without one it stays blank; switch to the list.';

  static Widget tiles() => TileLayer(urlTemplate: rasterTiles, userAgentPackageName: 'app.nomad.nomad_app');
}

class _Spot {
  const _Spot(this.title, this.detail, this.point, {required this.saved});
  final String title;
  final String detail;
  final LatLng point;
  final bool saved;
}

class EventsMapPage extends StatefulWidget {
  const EventsMapPage({super.key, required this.events, this.activities = const []});

  final List<NomadEvent> events;
  final List<({String name, double latitude, double longitude})> activities;

  @override
  State<EventsMapPage> createState() => _EventsMapPageState();
}

class _EventsMapPageState extends State<EventsMapPage> {
  bool listMode = false;

  static bool _real(double? lat, double? lon) =>
      lat != null && lon != null && lat.abs() <= 90 && lon.abs() <= 180 && !(lat == 0 && lon == 0);

  static String _time(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  List<_Spot> get spots => [
    for (final e in widget.events)
      if (_real(e.latitude, e.longitude))
        _Spot(
          e.title,
          '${_time(e.startsAt)} – ${_time(e.endsAt)}${e.location.isEmpty ? '' : '\n${e.location}'}${e.notes.isEmpty ? '' : '\n${e.notes}'}',
          LatLng(e.latitude!, e.longitude!),
          saved: true,
        ),
    for (final a in widget.activities)
      if (_real(a.latitude, a.longitude))
        _Spot(a.name, 'Found on OpenStreetMap', LatLng(a.latitude, a.longitude), saved: false),
  ];

  /// Planned events without a position: listed, never placed on the map.
  List<NomadEvent> get unplaced => [
    for (final e in widget.events)
      if (!_real(e.latitude, e.longitude)) e,
  ];

  void _details(_Spot s) => showModalBottomSheet<void>(
    context: context,
    builder: (sheet) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NomadText(
            s.saved ? 'In your plans' : 'Discovered activity',
            spec: NomadTypeTokens.labelMicro,
            color: sheet.nomadColors.inkTertiary,
          ),
          const SizedBox(height: 6),
          NomadText(s.title, spec: NomadTypeTokens.titleL),
          const SizedBox(height: 8),
          NomadText(s.detail, spec: NomadTypeTokens.bodyM),
          const SizedBox(height: 8),
          NomadText(
            '${s.point.latitude.toStringAsFixed(5)}, ${s.point.longitude.toStringAsFixed(5)}',
            spec: NomadTypeTokens.bodyS,
            color: sheet.nomadColors.inkSecondary,
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final all = spots;
    return Scaffold(
      backgroundColor: c.surfaceGround,
      appBar: AppBar(
        backgroundColor: c.surfaceGround,
        title: const Text('Activities map'),
        actions: [
          TextButton.icon(
            onPressed: () => setState(() => listMode = !listMode),
            icon: Icon(listMode ? Icons.map_outlined : Icons.list_alt),
            label: Text(listMode ? 'Map' : 'List'),
          ),
          // The SOS key owns the top-right corner on every screen.
          SizedBox(width: NomadLayout.of(context).sosReserveWidth),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: NomadText(
              listMode ? 'Available offline.' : EventsMapConfig.internetNotice,
              spec: NomadTypeTokens.bodyS,
              color: c.inkSecondary,
            ),
          ),
          Expanded(child: listMode || all.isEmpty ? _list(all) : _map(all)),
        ],
      ),
    );
  }

  Widget _list(List<_Spot> all) => ListView(
    padding: const EdgeInsets.only(bottom: 24),
    children: [
      if (all.isEmpty && !listMode)
        const Padding(
          padding: EdgeInsets.all(16),
          child: NomadNotice('Nothing here has a position yet, so there is nothing to place on a map.'),
        ),
      for (final s in all)
        ListTile(
          leading: Icon(s.saved ? Icons.event : Icons.place),
          title: Text(s.title),
          subtitle: Text(s.saved ? 'In your plans' : 'Discovered activity'),
          onTap: () => _details(s),
        ),
      for (final e in unplaced)
        ListTile(
          leading: const Icon(Icons.event_note_outlined),
          title: Text(e.title),
          subtitle: Text('${_time(e.startsAt)} · no position'),
        ),
      if (all.isEmpty && unplaced.isEmpty)
        const Padding(
          padding: EdgeInsets.all(16),
          child: NomadEmptyState(title: 'No activities yet', message: 'Search activities in Explore or add a plan.'),
        ),
    ],
  );

  Widget _map(List<_Spot> all) {
    final c = context.nomadColors;
    return Stack(
      children: [
        FlutterMap(
          options: MapOptions(
            initialCenter: all.first.point,
            initialZoom: 13,
            interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
          ),
          children: [
            EventsMapConfig.tiles(),
            MarkerLayer(
              markers: [
                for (final s in all)
                  Marker(
                    point: s.point,
                    width: 48,
                    height: 48,
                    child: Semantics(
                      button: true,
                      label: s.title,
                      child: GestureDetector(
                        onTap: () => _details(s),
                        child: Icon(
                          s.saved ? Icons.event : Icons.place,
                          color: s.saved ? c.accentNow : c.accentArrow,
                          size: 34,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const RichAttributionWidget(
              showFlutterMapAttribution: false,
              attributions: [TextSourceAttribution(EventsMapConfig.attribution)],
            ),
          ],
        ),
      ],
    );
  }
}
