import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'budget.dart';
import 'budget_screens.dart';
import 'discovery.dart';
import 'event_form.dart';
import 'events_map.dart';
import 'models.dart';
import 'repository.dart';
import 'scheduling.dart';

class EventsExperience extends StatefulWidget {
  const EventsExperience({super.key, required this.repository, required this.session, required this.budgets});

  final EventsRepository repository;
  final BudgetRepository budgets;
  final ValueListenable<NomadSession?> session;

  @override
  State<EventsExperience> createState() => _EventsExperienceState();
}

class _EventsExperienceState extends State<EventsExperience> with SingleTickerProviderStateMixin {
  static EventsRepository? activeRepository;
  static String activeUserId = 'offline';

  late final TabController tabs = TabController(length: 4, vsync: this);
  List<NomadEvent> events = const [];
  DateTime week = DateTime.now();
  Object? error;

  String get uid => widget.session.value?.userId ?? 'offline';

  @override
  void initState() {
    super.initState();
    activeRepository = widget.repository;
    activeUserId = uid;
    load();
  }

  @override
  void dispose() {
    tabs.dispose();
    super.dispose();
  }

  Future<void> load() async {
    activeRepository = widget.repository;
    activeUserId = uid;
    try {
      await widget.repository.init();
      final rows = await widget.repository.list(uid);
      if (mounted) {
        setState(() {
          events = rows;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  @override
  Widget build(BuildContext context) => Material(
    color: context.nomadColors.surfaceGround,
    child: NestedScrollView(
      headerSliverBuilder: (context, innerBoxIsScrolled) => [
        const NomadSliverAppBar(kicker: 'EVENTS & ACTIVITIES', title: 'Plan your journey'),
      ],
      body: Column(
        children: [
          TabBar(
            controller: tabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: const [
              Tab(text: 'Explore'),
              Tab(text: 'Plans'),
              Tab(text: 'Week'),
              Tab(text: 'Budget'),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: tabs,
              children: [
                Explore(service: ActivityDiscoveryService()),
                Plans(
                  events: events,
                  error: error,
                  onRefresh: load,
                  onEdit: edit,
                  onDelete: remove,
                  onMemory: memory,
                  onOpenExpenses: openExpenses,
                  onAdd: () => edit(),
                ),
                WeekView(events: events, anchor: week, onMove: (d) => setState(() => week = d), onEdit: edit),
                BudgetsTab(key: ValueKey('budgets-$uid'), repository: widget.budgets, userId: uid, events: events),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Future<void> edit([NomadEvent? old]) async {
    final trips = TravelDataScope.maybeOf(context)?.tripPlans ?? const <TripPlan>[];
    final event = await Navigator.of(context).push<NomadEvent>(
      MaterialPageRoute(
        builder: (_) => EventFormPage(userId: uid, initial: old, trips: trips),
      ),
    );
    if (event == null || !mounted) return;
    try {
      await widget.repository.save(event);
      await load();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Event saved.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> remove(NomadEvent event) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete event?'),
        content: Text('Remove ${event.title}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Delete')),
        ],
      ),
    );
    if (yes == true) {
      await widget.repository.delete(event.id, uid);
      await load();
    }
  }

  Future<void> openExpenses() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ExpenseHistoryPage(events: events, onEdit: edit, onDelete: remove),
      ),
    );
  }

  Future<void> memory(NomadEvent event) async {
    final existing = await widget.repository.memoryForEvent(uid, event.id);
    final experience = TextEditingController(text: existing?.experience ?? '');
    final practical = TextEditingController(text: existing?.practicalNotes ?? '');
    var date = existing?.visitDate ?? event.startsAt;
    var rating = existing?.rating;
    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text('Memory: ${event.title}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: experience,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: 'Your experience'),
                ),
                TextField(
                  controller: practical,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: 'Practical notes'),
                ),
                ListTile(
                  title: const Text('Visit date'),
                  subtitle: Text(_formatDateTime(date)),
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: dialogContext,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2100),
                      initialDate: date,
                    );
                    if (picked != null) setDialogState(() => date = DateTime(picked.year, picked.month, picked.day));
                  },
                ),
                DropdownButton<int?>(
                  value: rating,
                  isExpanded: true,
                  hint: const Text('Optional rating'),
                  onChanged: (value) => setDialogState(() => rating = value),
                  items: [
                    const DropdownMenuItem<int?>(value: null, child: Text('No rating')),
                    for (var value = 1; value <= 5; value++)
                      DropdownMenuItem<int?>(value: value, child: Text('$value / 5')),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            if (existing != null)
              TextButton(
                onPressed: () async {
                  await widget.repository.deleteMemory(existing.id, uid);
                  if (dialogContext.mounted) Navigator.pop(dialogContext, false);
                },
                child: const Text('Delete'),
              ),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (save == true) {
      try {
        await widget.repository.saveMemory(
          ActivityMemory(
            id: existing?.id ?? 'memory-${event.id}',
            userId: uid,
            eventId: event.id,
            experience: experience.text,
            visitDate: date,
            rating: rating,
            practicalNotes: practical.text,
          ),
        );
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Memory saved.')));
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
    experience.dispose();
    practical.dispose();
  }
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Sun 8 Nov" (with the year when it isn't this year).
String _formatDay(DateTime d) =>
    '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}${d.year == DateTime.now().year ? '' : ' ${d.year}'}';

/// "21:00"
String _formatTime(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// "Sun 8 Nov · 21:00"
String _formatDateTime(DateTime value) => '${_formatDay(value)} · ${_formatTime(value)}';

/// "Sun 8 Nov · 21:00–23:00", or both days when it ends on another day.
String _formatSpan(DateTime start, DateTime end) => DateUtils.isSameDay(start, end)
    ? '${_formatDateTime(start)}–${_formatTime(end)}'
    : '${_formatDateTime(start)} – ${_formatDateTime(end)}';

/// "21:00–23:00", or "21:00 – Mon 9 Nov · 01:00" when it ends on another day.
String _formatHours(DateTime start, DateTime end) => DateUtils.isSameDay(start, end)
    ? '${_formatTime(start)}–${_formatTime(end)}'
    : '${_formatTime(start)} – ${_formatDateTime(end)}';

/// "museum" → "Museum".
String _capitalized(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

/// The first parts of a long address ("Bab Bhar, Sfax Medina").
String _shortPlace(String location) =>
    location.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).take(2).join(', ');

class Plans extends StatelessWidget {
  const Plans({
    super.key,
    required this.events,
    required this.error,
    required this.onRefresh,
    required this.onEdit,
    required this.onDelete,
    required this.onMemory,
    required this.onOpenExpenses,
    required this.onAdd,
  });
  final List<NomadEvent> events;
  final Object? error;
  final Future<void> Function() onRefresh;
  final Future<void> Function(NomadEvent) onEdit;
  final Future<void> Function(NomadEvent) onDelete;
  final Future<void> Function(NomadEvent) onMemory;
  final VoidCallback onOpenExpenses;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: onRefresh,
    child: ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.paddingOf(context).bottom),
      children: [
        if (error != null) NomadErrorCard(message: 'Plans unavailable.', actionLabel: 'Retry', onAction: onRefresh),
        Row(
          children: [
            Expanded(child: NomadText('My plans', spec: NomadTypeTokens.titleM)),
            IconButton(tooltip: 'Add custom event', onPressed: onAdd, icon: const Icon(Icons.add)),
            IconButton(
              tooltip: 'Expense history',
              onPressed: onOpenExpenses,
              icon: const Icon(Icons.account_balance_wallet_outlined),
            ),
          ],
        ),
        if (events.isEmpty)
          const NomadEmptyState(title: 'No plans yet', message: 'Add an event or discover an activity.'),
        ..._section(context, 'Coming up', upcoming),
        ..._section(context, 'Past', past),
      ],
    ),
  );

  /// Still to come, soonest first.
  List<NomadEvent> get upcoming {
    final now = DateTime.now();
    return [
      for (final e in events)
        if (e.endsAt.isAfter(now)) e,
    ]..sort((a, b) => a.startsAt.compareTo(b.startsAt));
  }

  /// Already over, latest first.
  List<NomadEvent> get past {
    final now = DateTime.now();
    return [
      for (final e in events)
        if (!e.endsAt.isAfter(now)) e,
    ]..sort((a, b) => b.startsAt.compareTo(a.startsAt));
  }

  List<Widget> _section(BuildContext context, String title, List<NomadEvent> list) {
    if (list.isEmpty) return const [];
    return [
      Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 4),
        child: NomadText(title.toUpperCase(), spec: NomadTypeTokens.labelMicro, color: context.nomadColors.inkTertiary),
      ),
      for (final event in list) _card(context, event),
    ];
  }

  Widget _card(BuildContext context, NomadEvent event) {
    final cost = event.actualCost ?? event.estimatedCost;
    return Card(
      child: ListTile(
        onTap: () => onEdit(event),
        leading: Icon(event.type.icon),
        title: Text(event.title),
        subtitle: Text(
          [
            _formatSpan(event.startsAt, event.endsAt),
            [
              event.type.label,
              event.status.label,
              if (cost > 0) '${event.currency} ${cost.toStringAsFixed(cost == cost.roundToDouble() ? 0 : 2)}',
            ].join(' · '),
            if (event.location.trim().isNotEmpty) _shortPlace(event.location),
          ].join('\n'),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (event.latitude != null && event.longitude != null)
              IconButton(
                tooltip: 'Show on map',
                onPressed: () => showPlaceSheet(
                  context,
                  kind: event.type.label,
                  title: event.title,
                  point: LatLng(event.latitude!, event.longitude!),
                  details: event.location,
                ),
                icon: const Icon(Icons.place_outlined),
              ),
            IconButton(
              tooltip: 'Memories and notes',
              onPressed: () => onMemory(event),
              icon: const Icon(Icons.book_outlined),
            ),
            IconButton(tooltip: 'Delete', onPressed: () => onDelete(event), icon: const Icon(Icons.delete_outline)),
          ],
        ),
      ),
    );
  }
}

class WeekView extends StatelessWidget {
  const WeekView({super.key, required this.events, required this.anchor, required this.onMove, required this.onEdit});
  final List<NomadEvent> events;
  final DateTime anchor;
  final ValueChanged<DateTime> onMove;
  final Future<void> Function(NomadEvent) onEdit;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final groups = eventsByWeek(events, anchor);
    final today = DateUtils.dateOnly(DateTime.now());
    final thisWeek = groups.keys.any((d) => DateUtils.isSameDay(d, today));
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.paddingOf(context).bottom),
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Previous week',
              onPressed: () => onMove(anchor.subtract(const Duration(days: 7))),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Center(child: NomadText('Week of ${_formatDay(groups.keys.first)}', spec: NomadTypeTokens.titleM)),
            ),
            IconButton(
              tooltip: 'Next week',
              onPressed: () => onMove(anchor.add(const Duration(days: 7))),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        if (!thisWeek)
          Center(
            child: TextButton(onPressed: () => onMove(today), child: const Text('Back to this week')),
          ),
        for (final entry in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 4),
            child: Row(
              children: [
                NomadText(_formatDay(entry.key), spec: NomadTypeTokens.titleM),
                if (DateUtils.isSameDay(entry.key, today)) ...[
                  const SizedBox(width: 8),
                  NomadText('TODAY', spec: NomadTypeTokens.labelMicro, color: c.accentArrow),
                ],
              ],
            ),
          ),
          if (entry.value.isEmpty)
            NomadText('Nothing planned', spec: NomadTypeTokens.bodyS, color: c.inkTertiary)
          else
            for (final event in entry.value)
              Card(
                child: ListTile(
                  onTap: () => onEdit(event),
                  leading: Icon(event.type.icon),
                  title: Text(event.title),
                  subtitle: Text(
                    [
                      _formatHours(event.startsAt, event.endsAt),
                      event.type.label,
                      if (event.location.trim().isNotEmpty) _shortPlace(event.location),
                    ].join(' · '),
                  ),
                ),
              ),
        ],
      ],
    );
  }
}

class Explore extends StatefulWidget {
  const Explore({super.key, required this.service});
  final ActivityDiscoveryService service;

  @override
  State<Explore> createState() => _ExploreState();
}

class _ExploreState extends State<Explore> {
  final query = TextEditingController();
  List<DiscoveredActivity> results = const [];
  bool busy = false;
  bool searched = false;
  Object? error;
  String? selectedCategory;

  List<DiscoveredActivity> get filteredResults => filterDiscoveredActivities(results, selectedCategory);

  /// Cities of the account's trips still to come (soonest first), to explore in one tap.
  List<String> _destinations(BuildContext context) {
    final today = DateUtils.dateOnly(DateTime.now());
    final trips = [
      for (final t in TravelDataScope.maybeOf(context)?.tripPlans ?? const <TripPlan>[])
        if (!t.endDate.isBefore(today) && t.status != TripPlanStatus.cancelled) t,
    ]..sort((a, b) => a.startDate.compareTo(b.startDate));
    final out = <String>[];
    for (final t in trips) {
      final city = t.destination.split(',').first.trim();
      if (city.isNotEmpty && !out.contains(city)) out.add(city);
    }
    return out.take(4).toList();
  }

  Future<void> search() async {
    if (query.text.trim().isEmpty) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final found = await widget.service.search(query: query.text.trim());
      if (mounted) {
        setState(() {
          results = found;
          searched = true;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _openMap() async {
    final repository = _EventsExperienceState.activeRepository;
    if (repository == null) return;
    final saved = await repository.list(_EventsExperienceState.activeUserId);
    if (!mounted) return;
    final activities = [
      for (final item in filteredResults) (name: item.name, latitude: item.latitude, longitude: item.longitude),
    ];
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => EventsMapPage(events: saved, activities: activities),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final categories = <String>{for (final item in results) item.category.toLowerCase()}
      ..removeWhere((value) => value.trim().isEmpty);
    final filtered = filteredResults;
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.paddingOf(context).bottom),
      children: [
        Row(
          children: [
            Expanded(child: NomadText('Explore', spec: NomadTypeTokens.titleM)),
            IconButton(tooltip: 'Open activities map', onPressed: _openMap, icon: const Icon(Icons.map_outlined)),
          ],
        ),
        const Text('Needs an internet connection. Places come from OpenStreetMap; your saved plans work offline.'),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: query,
                onSubmitted: (_) => search(),
                decoration: const InputDecoration(labelText: 'Place to explore', hintText: 'e.g. Lisbon'),
              ),
            ),
            IconButton(tooltip: 'Search', onPressed: busy ? null : search, icon: const Icon(Icons.search)),
          ],
        ),
        if (!busy && results.isEmpty && _destinations(context).isNotEmpty) ...[
          const SizedBox(height: 12),
          NomadText('YOUR TRIPS', spec: NomadTypeTokens.labelMicro, color: context.nomadColors.inkTertiary),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final place in _destinations(context))
                ActionChip(
                  avatar: const Icon(Icons.travel_explore, size: 18),
                  label: Text(place),
                  onPressed: () {
                    query.text = place;
                    unawaited(search());
                  },
                ),
            ],
          ),
        ],
        if (categories.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                FilterChip(
                  label: const Text('All'),
                  selected: selectedCategory == null,
                  onSelected: (_) => setState(() => selectedCategory = null),
                ),
                for (final category in categories)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: FilterChip(
                      label: Text(_capitalized(category)),
                      selected: selectedCategory == category,
                      onSelected: (_) =>
                          setState(() => selectedCategory = selectedCategory == category ? null : category),
                    ),
                  ),
              ],
            ),
          ),
        if (busy) ...[
          const LinearProgressIndicator(),
          const Text('Searching OpenStreetMap. The free public servers can take up to a minute.'),
        ],
        if (error != null)
          NomadErrorCard(
            message: error is DiscoveryException ? '$error' : 'Activity search is unavailable right now.',
            actionLabel: 'Retry',
            onAction: search,
          ),
        if (!busy && error == null && results.isEmpty)
          Text(
            searched
                ? 'No named activities were found within ${ActivityDiscoveryService.radiusMeters ~/ 1000} km.'
                : 'Type a city or place to see attractions, museums and parks around it.',
          ),
        if (!busy && error == null && results.isNotEmpty && filtered.isEmpty)
          const Text('No activities match this category. Choose All to clear the filter.'),
        for (final result in filtered)
          Card(
            child: ListTile(
              onTap: () => _save(result),
              title: Text(result.name),
              subtitle: Text('${_capitalized(result.category)} · ${result.source}'),
              trailing: const Icon(Icons.add_circle_outline, semanticLabel: 'Save to plans'),
            ),
          ),
      ],
    );
  }

  Future<void> _save(DiscoveredActivity item) async {
    final repository = _EventsExperienceState.activeRepository;
    if (repository == null) return;
    var start = DateTime.now().add(const Duration(days: 1));
    start = DateTime(start.year, start.month, start.day, 10);
    var end = start.add(const Duration(hours: 2));
    final notes = TextEditingController();
    final scheduled = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text('Schedule ${item.name}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('${item.category} · ${item.source}'),
                if (item.description.trim().isNotEmpty) Text(item.description),
                Text('${item.latitude.toStringAsFixed(5)}, ${item.longitude.toStringAsFixed(5)}'),
                if (item.website != null) Text(item.website!),
                ListTile(
                  title: const Text('Start'),
                  subtitle: Text(_formatDateTime(start)),
                  onTap: () async {
                    final date = await showDatePicker(
                      context: dialogContext,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2100),
                      initialDate: start,
                    );
                    if (date == null || !dialogContext.mounted) return;
                    final time = await showTimePicker(
                      context: dialogContext,
                      initialTime: TimeOfDay.fromDateTime(start),
                    );
                    if (time != null) {
                      setDialogState(() => start = DateTime(date.year, date.month, date.day, time.hour, time.minute));
                    }
                  },
                ),
                ListTile(
                  title: const Text('End'),
                  subtitle: Text(_formatDateTime(end)),
                  onTap: () async {
                    final date = await showDatePicker(
                      context: dialogContext,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2100),
                      initialDate: end,
                    );
                    if (date == null || !dialogContext.mounted) return;
                    final time = await showTimePicker(context: dialogContext, initialTime: TimeOfDay.fromDateTime(end));
                    if (time != null) {
                      setDialogState(() => end = DateTime(date.year, date.month, date.day, time.hour, time.minute));
                    }
                  },
                ),
                TextField(
                  controller: notes,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: 'Notes (optional)'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (end.isAfter(start)) {
                  Navigator.pop(dialogContext, true);
                } else {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('End time must be after start time.')));
                }
              },
              child: const Text('Save to Plans'),
            ),
          ],
        ),
      ),
    );
    if (scheduled == true) {
      try {
        final added = await repository.saveDiscovered(
          providerId: item.id,
          userId: _EventsExperienceState.activeUserId,
          title: item.name,
          category: item.category,
          latitude: item.latitude,
          longitude: item.longitude,
          source: item.source,
          website: item.website,
          startsAt: start,
          endsAt: end,
          notes: notes.text,
        );
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(added ? 'Saved to Plans.' : 'Already saved in Plans.')));
        }
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
    notes.dispose();
  }

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }
}

class ExpenseHistoryPage extends StatelessWidget {
  const ExpenseHistoryPage({super.key, required this.events, required this.onEdit, required this.onDelete});
  final List<NomadEvent> events;
  final Future<void> Function(NomadEvent) onEdit;
  final Future<void> Function(NomadEvent) onDelete;

  @override
  Widget build(BuildContext context) {
    final planned = <String, double>{};
    final actual = <String, double>{};
    for (final event in events) {
      planned[event.currency] = (planned[event.currency] ?? 0) + event.estimatedCost;
      if (event.actualCost != null) actual[event.currency] = (actual[event.currency] ?? 0) + event.actualCost!;
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Expense history')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.paddingOf(context).bottom),
        children: [
          if (events.isEmpty)
            const NomadEmptyState(title: 'No expenses yet', message: 'Add an estimated or actual cost to an activity.'),
          if (planned.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Totals by currency'),
                    for (final currency in planned.keys)
                      Text(
                        '$currency · planned ${planned[currency]!.toStringAsFixed(2)}${actual.containsKey(currency) ? ' · actual ${actual[currency]!.toStringAsFixed(2)}' : ''}',
                      ),
                  ],
                ),
              ),
            ),
          for (final event in events)
            Card(
              child: ListTile(
                onTap: () => onEdit(event),
                title: Text(event.title),
                subtitle: Text(
                  '${event.currency} · estimated ${event.estimatedCost.toStringAsFixed(2)}${event.actualCost == null ? '' : ' · actual ${event.actualCost!.toStringAsFixed(2)}'}\nTap to edit activity details',
                ),
                isThreeLine: true,
                trailing: IconButton(
                  tooltip: 'Delete activity',
                  onPressed: () => onDelete(event),
                  icon: const Icon(Icons.delete_outline),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
