import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'models.dart';

extension NomadEventTypeLabel on NomadEventType {
  String get label => switch (this) {
    NomadEventType.touristActivity => 'Activity',
    NomadEventType.meal => 'Meal',
    NomadEventType.restPeriod => 'Rest',
  };

  IconData get icon => switch (this) {
    NomadEventType.touristActivity => Icons.attractions_outlined,
    NomadEventType.meal => Icons.restaurant_outlined,
    NomadEventType.restPeriod => Icons.bedtime_outlined,
  };
}

extension NomadEventStatusLabel on NomadEventStatus {
  String get label => switch (this) {
    NomadEventStatus.planned => 'Planned',
    NomadEventStatus.confirmed => 'Confirmed',
    NomadEventStatus.completed => 'Done',
    NomadEventStatus.cancelled => 'Cancelled',
  };
}

/// Add or edit an event. Returns the event to save; nothing is stored here.
class EventFormPage extends StatefulWidget {
  const EventFormPage({super.key, required this.userId, this.initial, this.trips = const []});
  final String userId;
  final NomadEvent? initial;

  /// The account's trips, so an event can belong to one (optional).
  final List<TripPlan> trips;

  @override
  State<EventFormPage> createState() => _EventFormPageState();
}

class _EventFormPageState extends State<EventFormPage> {
  NomadEvent? get old => widget.initial;
  late final title = TextEditingController(text: old?.title ?? '');
  late final category = TextEditingController(text: old?.category ?? '');
  late final location = TextEditingController(text: old?.location ?? '');
  late final notes = TextEditingController(text: old?.notes ?? '');
  late final estimated = TextEditingController(
    text: old == null || old!.estimatedCost == 0 ? '' : _money(old!.estimatedCost),
  );
  late final actual = TextEditingController(text: old?.actualCost == null ? '' : _money(old!.actualCost!));
  late final currency = TextEditingController(text: old?.currency ?? 'USD');
  late NomadEventType type = old?.type ?? NomadEventType.touristActivity;
  late NomadEventStatus status = old?.status ?? NomadEventStatus.planned;
  late DateTime start = old?.startsAt ?? _nextHour();
  late DateTime end = old?.endsAt ?? start.add(const Duration(hours: 1));
  late double? latitude = old?.latitude;
  late double? longitude = old?.longitude;
  late String? tripId = widget.trips.any((t) => t.id == old?.tripPlanId) ? old?.tripPlanId : null;
  String? problem;

  static DateTime _nextHour() {
    final n = DateTime.now().add(const Duration(hours: 1));
    return DateTime(n.year, n.month, n.day, n.hour);
  }

  static String _money(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  @override
  void dispose() {
    for (final c in [title, category, location, notes, estimated, actual, currency]) {
      c.dispose();
    }
    super.dispose();
  }

  String _when(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} · '
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  Future<DateTime?> _pick(DateTime from) async {
    final date = await showDatePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDate: from,
    );
    if (date == null || !mounted) return null;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(from));
    if (time == null) return null;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  Future<void> _pickPlace() async {
    final picked = await Navigator.of(context).push<PickedLocation>(
      MaterialPageRoute(
        builder: (_) => MapLocationPicker(
          title: 'Where is it?',
          initial: latitude != null && longitude != null ? LatLng(latitude!, longitude!) : null,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      latitude = picked.point.latitude;
      longitude = picked.point.longitude;
      if (location.text.trim().isEmpty && picked.label.isNotEmpty && picked.label != 'My position') {
        location.text = picked.label;
      }
    });
  }

  void _save() {
    final est = estimated.text.trim().isEmpty ? 0.0 : double.tryParse(estimated.text.trim().replaceAll(',', '.'));
    final act = actual.text.trim().isEmpty ? null : double.tryParse(actual.text.trim().replaceAll(',', '.'));
    final code = currency.text.trim().toUpperCase();
    final error = title.text.trim().isEmpty
        ? 'Give the event a title.'
        : !end.isAfter(start)
        ? 'The end must be after the start.'
        : est == null || est < 0 || (actual.text.trim().isNotEmpty && (act == null || act < 0))
        ? 'Costs must be numbers of zero or more.'
        : !RegExp(r'^[A-Z]{3}$').hasMatch(code)
        ? 'Use a three-letter currency code, e.g. TND or EUR.'
        : null;
    if (error != null) return setState(() => problem = error);
    Navigator.pop(
      context,
      NomadEvent(
        id: old?.id ?? 'event-${DateTime.now().microsecondsSinceEpoch}',
        userId: widget.userId,
        title: title.text.trim(),
        description: old?.description ?? '',
        category: category.text.trim(),
        location: location.text.trim(),
        notes: notes.text.trim(),
        type: type,
        status: status,
        startsAt: start,
        endsAt: end,
        latitude: latitude,
        longitude: longitude,
        providerId: old?.providerId,
        source: old?.source,
        website: old?.website,
        tripPlanId: tripId,
        estimatedCost: est!,
        actualCost: act,
        currency: code,
        timeZone: old?.timeZone ?? DateTime.now().timeZoneName,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final hasPlace = latitude != null && longitude != null;
    final duration = end.difference(start);
    return Scaffold(
      backgroundColor: c.surfaceGround,
      appBar: AppBar(
        backgroundColor: c.surfaceGround,
        title: Text(old == null ? 'Add event' : 'Edit event'),
        actions: [SizedBox(width: NomadLayout.of(context).sosReserveWidth)],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            NomadTextField(label: 'Title', controller: title, hint: 'e.g. Medina walking tour'),
            const SizedBox(height: 16),
            NomadText('Type', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final t in NomadEventType.values)
                  ChoiceChip(
                    avatar: Icon(t.icon, size: 18),
                    label: Text(t.label),
                    selected: type == t,
                    onSelected: (_) => setState(() => type = t),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            NomadText('When', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.play_circle_outline),
              title: const Text('Starts'),
              subtitle: Text(_when(start)),
              onTap: () async {
                final v = await _pick(start);
                if (v == null) return;
                setState(() {
                  // Keep the same length when the start moves.
                  end = v.add(end.isAfter(start) ? duration : const Duration(hours: 1));
                  start = v;
                });
              },
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.stop_circle_outlined),
              title: const Text('Ends'),
              subtitle: Text(
                '${_when(end)}${end.isAfter(start) ? ' · ${duration.inHours}h ${(duration.inMinutes % 60).toString().padLeft(2, '0')}' : ''}',
              ),
              onTap: () async {
                final v = await _pick(end);
                if (v != null) setState(() => end = v);
              },
            ),
            const SizedBox(height: 8),
            NomadTextField(label: 'Place (optional)', controller: location, hint: 'Address or venue'),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(hasPlace ? Icons.place : Icons.place_outlined, color: hasPlace ? c.accentArrow : c.inkTertiary),
                const SizedBox(width: 8),
                Expanded(
                  child: NomadText(
                    hasPlace
                        ? 'On the map · ${latitude!.toStringAsFixed(5)}, ${longitude!.toStringAsFixed(5)}'
                        : 'Not on the map yet',
                    spec: NomadTypeTokens.bodyS,
                    color: c.inkSecondary,
                  ),
                ),
                if (hasPlace)
                  IconButton(
                    tooltip: 'Remove from the map',
                    onPressed: () => setState(() => latitude = longitude = null),
                    icon: const Icon(Icons.close),
                  ),
                TextButton(onPressed: _pickPlace, child: Text(hasPlace ? 'Change' : 'Pick on map')),
              ],
            ),
            if (widget.trips.isNotEmpty) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<String?>(
                initialValue: tripId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Part of a trip (optional)'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('No trip')),
                  for (final t in widget.trips)
                    DropdownMenuItem<String?>(
                      value: t.id,
                      child: Text('${t.title} · ${t.destination}', overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => setState(() => tripId = v),
              ),
            ],
            const SizedBox(height: 16),
            NomadText('Status', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                for (final s in NomadEventStatus.values)
                  ChoiceChip(
                    label: Text(s.label),
                    selected: status == s,
                    onSelected: (_) => setState(() => status = s),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            NomadTextField(label: 'Category (optional)', controller: category, hint: 'e.g. Museum, Hike'),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: NomadTextField(
                    label: 'Estimated cost',
                    controller: estimated,
                    hint: '0',
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: NomadTextField(
                    label: 'Actual cost',
                    controller: actual,
                    hint: 'Optional',
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 88,
                  child: NomadTextField(label: 'Currency', controller: currency),
                ),
              ],
            ),
            const SizedBox(height: 12),
            NomadTextField(label: 'Notes (optional)', controller: notes, minLines: 2, maxLines: 4),
            if (problem != null) ...[const SizedBox(height: 12), NomadNotice(problem!, problem: true)],
            const SizedBox(height: 16),
            NomadButton(label: old == null ? 'Add event' : 'Save changes', expand: true, onPressed: _save),
          ],
        ),
      ),
    );
  }
}
