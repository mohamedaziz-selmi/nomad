import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'models.dart';
import 'repository.dart';
import 'services.dart';

/// One thing on the Groups map: a meeting point, a member's shared location
/// or an attraction found on OpenStreetMap. Only real coordinates get here.
class _Place {
  const _Place(this.kind, this.title, this.detail, this.point, {this.actionLabel, this.action});
  final String kind;
  final String title;
  final String detail;
  final LatLng point;

  /// Save or remove the place, from its sheet.
  final String? actionLabel;
  final VoidCallback? action;
}

class GroupsMapPage extends StatefulWidget {
  const GroupsMapPage({super.key, required this.repository, required this.session, this.group, this.embedded = false});
  final GroupsRepository repository;
  final NomadSession? session;
  final TravelGroup? group;
  final bool embedded;
  @override
  State<GroupsMapPage> createState() => _GroupsMapState();
}

class _GroupsMapState extends State<GroupsMapPage> {
  final _map = MapController();
  LatLng? _here;
  List<MeetingPoint> points = const [];
  List<Attraction> attractions = const [];
  List<SavedAttraction> saved = const [];
  String? message;
  bool loading = false;
  bool listMode = false;
  bool _mapReady = false;
  String? category;
  String get userId => widget.session?.userId ?? 'offline';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  Future<void> _loadSaved() async {
    try {
      final rows = await widget.repository.savedAttractions(userId);
      if (mounted) setState(() => saved = rows);
    } catch (_) {
      // Saved places are a convenience: the map works without them.
    }
  }

  Future<void> _save(Attraction a) async {
    try {
      await widget.repository.saveAttraction(a.saved(userId));
      await _loadSaved();
      if (mounted)
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text('${a.name} saved. It stays available offline.')));
    } catch (_) {
      if (mounted) setState(() => message = 'This place could not be saved.');
    }
  }

  Future<void> _unsave(SavedAttraction a) async {
    try {
      await widget.repository.removeSavedAttraction(userId, a.id);
      await _loadSaved();
      if (mounted)
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text('${a.name} removed from saved places.')));
    } catch (_) {
      if (mounted) setState(() => message = 'This place could not be removed.');
    }
  }

  bool _isSaved(Attraction a) =>
      saved.any((s) => s.source == a.source && s.latitude == a.latitude && s.longitude == a.longitude);

  Future<void> _load() async {
    await _loadSaved();
    final group = widget.group;
    if (group == null) {
      final first = _places.firstOrNull;
      if (first != null) _move(first.point, 13);
      return;
    }
    try {
      final p = await widget.repository.meetingPoints(group.id, viewerId: userId);
      if (!mounted) return;
      setState(() {
        points = p;
      });
      final first = _places.firstOrNull;
      if (first != null) _move(first.point, 13);
    } on GroupsRepositoryException catch (e) {
      if (mounted) setState(() => message = e.message);
    } catch (_) {
      if (mounted) setState(() => message = 'Meeting points could not be loaded.');
    }
  }

  List<_Place> get _places => [
    for (final p in points)
      if (isValidCoordinate(p.latitude, p.longitude))
        _Place(
          'Meeting point',
          p.name,
          [p.address, p.description].where((s) => s.trim().isNotEmpty).join('\n'),
          LatLng(p.latitude, p.longitude),
        ),
    for (final s in saved)
      if (isValidCoordinate(s.latitude, s.longitude))
        _Place(
          'Saved place',
          s.name,
          [s.category, s.address, s.description, 'Source: ${s.source}'].where((t) => t.trim().isNotEmpty).join('\n'),
          LatLng(s.latitude, s.longitude),
          actionLabel: 'Remove from saved places',
          action: () => _unsave(s),
        ),
    for (final a in attractions)
      if ((category == null || a.category == category) && !_isSaved(a))
        _Place(
          a.category,
          a.name,
          [
            if (a.distanceLabel.isNotEmpty) '${a.distanceLabel} away',
            a.address,
            a.description,
            'Source: ${a.source}',
          ].join('\n'),
          a.point,
          actionLabel: 'Save place',
          action: () => _save(a),
        ),
  ];

  void _move(LatLng to, double zoom) {
    if (_mapReady) _map.move(to, zoom);
  }

  /// The search center: your position, else the first real place, else nothing.
  LatLng? get _searchCenter => _here ?? _places.firstOrNull?.point;

  Future<void> _locate() async {
    final result = await groupsCurrentPosition();
    if (!mounted) return;
    if (result.$1 != null) {
      setState(() {
        _here = result.$1;
        message = null;
      });
      _move(result.$1!, 14);
    } else {
      setState(() => message = result.$2);
    }
  }

  Future<void> _search() async {
    final center = _searchCenter;
    if (center == null) {
      setState(() => message = 'Use your location or add a meeting point first, so NOMAD knows where to look.');
      return;
    }
    setState(() {
      loading = true;
      message = null;
    });
    try {
      final result = await NearbyAttractionsService().around(center);
      if (!mounted) return;
      setState(() {
        attractions = result;
        if (result.isEmpty) message = 'No named places were found nearby.';
      });
    } on NearbyException catch (e) {
      if (mounted) setState(() => message = e.message);
    } catch (_) {
      if (mounted) setState(() => message = NearbyProblem.provider.message);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void _details(_Place place) => showPlaceSheet(
    context,
    kind: place.kind,
    title: place.title,
    point: place.point,
    details: place.detail,
    actionLabel: place.actionLabel,
    onAction: place.action,
  );

  IconData _icon(String kind) => switch (kind) {
    'Meeting point' => Icons.flag_outlined,
    'Shared location' => Icons.person_pin_circle_outlined,
    'Saved place' => Icons.bookmark,
    _ => Icons.place_outlined,
  };

  Widget _mapView(List<_Place> places) {
    final colors = context.nomadColors;
    final start = _here ?? places.firstOrNull?.point ?? GroupsMapConfig.fallbackCenter;
    return Stack(
      children: [
        FlutterMap(
          mapController: _map,
          options: MapOptions(
            initialCenter: start,
            initialZoom: places.isEmpty && _here == null ? 5 : 13,
            onMapReady: () => _mapReady = true,
            interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
          ),
          children: [
            GroupsMapConfig.tiles(),
            MarkerLayer(
              markers: [
                for (final place in places)
                  Marker(
                    point: place.point,
                    width: 48,
                    height: 48,
                    child: Semantics(
                      button: true,
                      label: '${place.kind}: ${place.title}',
                      child: GestureDetector(
                        onTap: () => _details(place),
                        child: Icon(
                          _icon(place.kind),
                          size: 34,
                          color: switch (place.kind) {
                            'Meeting point' => colors.accentArrow,
                            'Shared location' => colors.accentNow,
                            'Saved place' => colors.accentArrow,
                            _ => colors.accentMeadow,
                          },
                        ),
                      ),
                    ),
                  ),
                if (_here != null)
                  Marker(
                    point: _here!,
                    width: 28,
                    height: 28,
                    child: Icon(Icons.my_location, size: 22, color: colors.accentNow),
                  ),
              ],
            ),
            GroupsMapConfig.attribution(),
          ],
        ),
        if (places.isEmpty)
          Positioned(
            left: 12,
            right: 12,
            top: 12,
            child: NomadNotice(
              widget.group == null
                  ? 'Nothing to show yet. Use your location, then look for nearby attractions and save the ones you like.'
                  : 'This group has no meeting points with a position yet.',
            ),
          ),
      ],
    );
  }

  Widget _listView(List<_Place> places) => places.isEmpty
      ? ListView(
          padding: const EdgeInsets.all(16),
          children: const [
            NomadEmptyState(
              title: 'No places yet',
              message: 'Meeting points, saved places and nearby attractions appear here.',
            ),
          ],
        )
      : ListView.separated(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: places.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, i) => ListTile(
            leading: Icon(_icon(places[i].kind)),
            title: Text(places[i].title),
            subtitle: Text(places[i].kind),
            onTap: () => _details(places[i]),
          ),
        );

  @override
  Widget build(BuildContext context) {
    final colors = context.nomadColors;
    final places = _places;
    final body = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: NomadText(
                  listMode ? 'Available offline: the list of saved places.' : GroupsMapConfig.internetNotice,
                  spec: NomadTypeTokens.bodyS,
                  color: colors.inkSecondary,
                ),
              ),
              TextButton.icon(
                onPressed: () => setState(() => listMode = !listMode),
                icon: Icon(listMode ? Icons.map_outlined : Icons.list_alt),
                label: Text(listMode ? 'Map' : 'List'),
              ),
            ],
          ),
        ),
        if (attractions.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    label: Text('All (${attractions.length})'),
                    selected: category == null,
                    onSelected: (_) => setState(() => category = null),
                  ),
                ),
                for (final cat in NearbyAttractionsService.categories)
                  if (attractions.any((a) => a.category == cat))
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: FilterChip(
                        label: Text('$cat (${attractions.where((a) => a.category == cat).length})'),
                        selected: category == cat,
                        onSelected: (_) => setState(() => category = category == cat ? null : cat),
                      ),
                    ),
              ],
            ),
          ),
        Expanded(child: listMode ? _listView(places) : _mapView(places)),
        if (message != null) Padding(padding: const EdgeInsets.all(8), child: NomadNotice(message!, problem: true)),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              NomadButton.secondary(label: 'Use my location', compact: true, onPressed: _locate),
              NomadButton(
                label: loading ? 'Searching… (up to a minute)' : 'Nearby attractions (online)',
                compact: true,
                onPressed: loading ? null : _search,
              ),
            ],
          ),
        ),
      ],
    );
    if (widget.embedded) return body;
    return Scaffold(
      backgroundColor: colors.surfaceGround,
      appBar: AppBar(
        backgroundColor: colors.surfaceGround,
        title: Text(widget.group == null ? 'Explore' : '${widget.group!.name} · map'),
      ),
      body: SafeArea(top: false, child: body),
    );
  }
}
