part of 'travelers_screens.dart';

/// The country of a trip's destination when it can be recognised
/// ("Lisbon, Portugal" → Portugal); null otherwise. Never guessed further.
Country? destinationCountry(String destination) {
  final parts = destination.split(',').map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
  for (final part in parts.reversed) {
    final c = Countries.lookup(part);
    if (c != null) return c;
  }
  return null;
}

/// Travel history: the account's own trips (from Bookings), by phase.
class TripsScreen extends StatefulWidget {
  const TripsScreen({super.key, required this.store, required this.accounts, required this.ownerId});
  final TravelersStore store;
  final LocalAccounts accounts;
  final String ownerId;
  @override
  State<TripsScreen> createState() => _TripsScreenState();
}

class _TripsScreenState extends State<TripsScreen> {
  late Future<List<(OwnedTrip, List<TripParticipant>)>> _data = widget.store.travelHistory(widget.ownerId);

  @override
  void initState() {
    super.initState();
    widget.store.tripScreenChanges.addListener(_reload);
  }

  @override
  void dispose() {
    widget.store.tripScreenChanges.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _data = widget.store.travelHistory(widget.ownerId);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    if (!widget.store.canAssignTrips) {
      return _page(
        context,
        kicker: 'Profile',
        title: 'Trips',
        children: const [NomadNotice('Trips aren’t available on this build.')],
      );
    }
    return FutureBuilder<List<(OwnedTrip, List<TripParticipant>)>>(
      future: _data,
      builder: (context, snap) {
        final rows = snap.data;
        final now = DateTime.now();
        final byPhase = <OwnedTripPhase, List<(OwnedTrip, List<TripParticipant>)>>{};
        for (final row in rows ?? const <(OwnedTrip, List<TripParticipant>)>[]) {
          byPhase.putIfAbsent(row.$1.phaseOn(now), () => []).add(row);
        }
        return _page(
          context,
          kicker: 'Profile · your trips from Bookings',
          title: 'Trips',
          children: [
            if (snap.hasError)
              NomadErrorCard(message: 'Trips could not be loaded.', actionLabel: 'Retry', onAction: _reload),
            if (rows == null && !snap.hasError) const NomadSkeleton(lines: 3),
            if (rows != null && rows.isEmpty)
              const NomadEmptyState(
                title: 'No trips yet',
                message: 'Trips you create in Bookings while signed in appear here. Older trips made before trips belonged to an account are not linked to anyone.',
              ),
            for (final phase in OwnedTripPhase.values)
              if (byPhase[phase] case final list? when list.isNotEmpty)
                NomadSection(
                  title: '${phase.label} (${list.length})',
                  children: [
                    for (final (trip, people) in list)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(switch (phase) {
                          OwnedTripPhase.upcoming => Icons.flight_takeoff,
                          OwnedTripPhase.current => Icons.luggage_outlined,
                          OwnedTripPhase.completed => Icons.check_circle_outline,
                          OwnedTripPhase.cancelled => Icons.cancel_outlined,
                        }),
                        title: Text(trip.title),
                        subtitle: Text(
                          [
                            trip.destination,
                            '${_day(trip.startDate)} – ${_day(trip.endDate)}',
                            people.isEmpty ? 'No travelers added' : people.map((p) => p.name).join(', '),
                          ].where((s) => s.isNotEmpty).join('\n'),
                        ),
                        isThreeLine: true,
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => TripDetailScreen(
                              store: widget.store,
                              accounts: widget.accounts,
                              ownerId: widget.ownerId,
                              tripId: trip.id,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
            const SizedBox(height: 8),
            NomadText(
              'Trips themselves are created and edited in Bookings.',
              spec: NomadTypeTokens.bodyS,
              color: c.inkTertiary,
            ),
          ],
        );
      },
    );
  }
}

class _TripData {
  const _TripData(
    this.trip,
    this.people,
    this.checklist,
    this.requirements,
    this.outstanding,
    this.travelers,
    this.companions,
  );
  final OwnedTrip? trip;
  final List<TripParticipant> people;
  final List<ChecklistItem> checklist;
  final List<DestinationRequirement> requirements;
  final List<DestinationRequirement> outstanding;
  final List<Traveler> travelers;
  final List<Companion> companions;
}

/// One trip: who's going, what to prepare, and what the destination needs.
class TripDetailScreen extends StatefulWidget {
  const TripDetailScreen({
    super.key,
    required this.store,
    required this.accounts,
    required this.ownerId,
    required this.tripId,
  });
  final TravelersStore store;
  final LocalAccounts accounts;
  final String ownerId;
  final String tripId;
  @override
  State<TripDetailScreen> createState() => _TripDetailScreenState();
}

class _TripDetailScreenState extends State<TripDetailScreen> {
  late Future<_TripData> _data = _fetch();

  Future<_TripData> _fetch() async {
    final trip = await widget.store.ownedTrip(widget.ownerId, widget.tripId);
    final country = trip == null ? null : destinationCountry(trip.destination);
    return _TripData(
      trip,
      await widget.store.participants(widget.ownerId, widget.tripId),
      await widget.store.checklist(widget.ownerId, widget.tripId),
      country == null
          ? const []
          : await widget.store.requirements(widget.ownerId, countryIso: country.iso, tripId: widget.tripId),
      await widget.store.outstandingRequirements(widget.ownerId, widget.tripId, country?.iso),
      await widget.store.travelers(widget.ownerId),
      await widget.store.companions(widget.ownerId),
    );
  }

  @override
  void initState() {
    super.initState();
    widget.store.tripScreenChanges.addListener(_reload);
  }

  @override
  void dispose() {
    widget.store.tripScreenChanges.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _data = _fetch();
      });
    }
  }

  Future<void> _run(Future<void> Function() action, [String? done]) async {
    try {
      await action();
      if (done != null && mounted) _say(context, done);
    } catch (e) {
      if (mounted) _say(context, e);
    }
  }

  bool _adding = false;

  /// "Add everyone": every traveler and companion not on the trip yet, in one
  /// go, with a summary and an Undo.
  Future<void> _addEveryone() async {
    if (_adding) return;
    setState(() => _adding = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final result = await widget.store.addEveryoneToTrip(widget.ownerId, widget.tripId);
      final store = widget.store;
      final owner = widget.ownerId;
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(result.summary),
          duration: const Duration(seconds: 8),
          action: result.added.isEmpty
              ? null
              : SnackBarAction(
                  label: 'Undo',
                  onPressed: () async {
                    try {
                      await store.removeAssignments(owner, result.added.map((a) => a.id));
                      messenger.showSnackBar(
                        SnackBar(
                          content: Text(
                            'Removed the ${result.added.length} ${result.added.length == 1 ? 'person' : 'people'} just added.',
                          ),
                        ),
                      );
                    } catch (_) {
                      messenger.showSnackBar(const SnackBar(content: Text('That could not be undone. Try again.')));
                    }
                  },
                ),
        ),
      );
    } catch (e) {
      if (mounted) _say(context, e);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _addPerson(_TripData data, {required bool companion}) async {
    final taken = {for (final p in data.people) p.personId};
    final options = companion
        ? [
            for (final p in data.companions)
              if (!taken.contains(p.id)) (p.id, p.fullName),
          ]
        : [
            for (final t in data.travelers)
              if (!taken.contains(t.id)) (t.id, t.fullName),
          ];
    String? chosen = options.firstOrNull?.$1;
    var role = companion
        ? AssignmentRole.companion
        : (data.people.isEmpty ? AssignmentRole.primaryTraveler : AssignmentRole.companion);
    var createNew = companion && options.isEmpty;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: Text(companion ? 'Add a companion' : 'Add a traveler'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (companion)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: createNew,
                  onChanged: options.isEmpty ? null : (v) => set(() => createNew = v),
                  title: const Text('Create a new companion'),
                ),
              if (!createNew)
                options.isEmpty
                    ? Text(
                        companion
                            ? 'Every saved companion is already on this trip.'
                            : 'Every traveler is already on this trip.',
                      )
                    : DropdownButton<String>(
                        value: chosen,
                        isExpanded: true,
                        items: [for (final (id, name) in options) DropdownMenuItem(value: id, child: Text(name))],
                        onChanged: (v) => set(() => chosen = v),
                      ),
              DropdownButton<AssignmentRole>(
                value: role,
                isExpanded: true,
                items: [for (final r in AssignmentRole.values) DropdownMenuItem(value: r, child: Text(r.label))],
                onChanged: (v) => set(() => role = v ?? role),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Add')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    var personId = chosen;
    if (companion && createNew) {
      final made = await showModalBottomSheet<Companion>(
        context: context,
        isScrollControlled: true,
        builder: (_) => CompanionForm(store: widget.store, ownerId: widget.ownerId),
      );
      if (made == null || !mounted) return;
      try {
        personId = (await widget.store.saveCompanion(made)).id;
      } catch (e) {
        if (mounted) _say(context, e);
        return;
      }
    }
    if (personId == null) return;
    await _run(
      () => widget.store
          .saveAssignment(
            TripAssignment(
              id: TravelersStore.newId('asg'),
              ownerId: widget.ownerId,
              tripId: widget.tripId,
              companionId: companion ? personId : null,
              travelerId: companion ? null : personId,
              role: role,
              createdAt: DateTime.now(),
            ),
          )
          .then((_) {}),
      'Added to the trip.',
    );
  }

  Future<void> _editItem(OwnedTrip trip, _TripData data, [ChecklistItem? old]) async {
    final values = [old?.title ?? '', old?.notes ?? ''];
    String? person = old?.personId == null ? null : '${old!.personKind!.name}:${old.personId}';
    DateTime? due = old?.dueOn;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => _DialogFields(
        values: values,
        builder: (_, fields) {
          final title = fields[0], notes = fields[1];
          return StatefulBuilder(
            builder: (d, set) => AlertDialog(
              title: Text(old == null ? 'Checklist item' : 'Edit item'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: title,
                      decoration: const InputDecoration(labelText: 'What to prepare'),
                    ),
                    TextField(
                      controller: notes,
                      maxLines: 2,
                      decoration: const InputDecoration(labelText: 'Notes (optional)'),
                    ),
                    DropdownButton<String?>(
                      value: person,
                      isExpanded: true,
                      items: [
                        const DropdownMenuItem<String?>(value: null, child: Text('Everyone on the trip')),
                        for (final p in data.people)
                          DropdownMenuItem<String?>(
                            value: '${p.holder.name}:${p.personId}',
                            child: Text('For ${p.name}'),
                          ),
                      ],
                      onChanged: (v) => set(() => person = v),
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Due (optional)'),
                      subtitle: Text(due == null ? 'No date' : _day(due!)),
                      onTap: () async {
                        final v = await showDatePicker(
                          context: d,
                          firstDate: DateTime(2020),
                          lastDate: trip.endDate,
                          initialDate: due ?? DateTime.now(),
                        );
                        if (v != null) set(() => due = v);
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
                FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Save')),
              ],
            ),
          );
        },
      ),
    );
    final t = values[0], n = values[1];
    if (ok != true) return;
    final parts = person?.split(':');
    await _run(
      () => widget.store
          .saveChecklistItem(
            ChecklistItem(
              id: old?.id ?? TravelersStore.newId('chk'),
              ownerId: widget.ownerId,
              tripId: widget.tripId,
              title: t,
              notes: n,
              done: old?.done ?? false,
              dueOn: due,
              personKind: parts == null ? null : DocumentHolder.parse(parts[0]),
              personId: parts?[1],
              requirementId: old?.requirementId,
              createdAt: old?.createdAt ?? DateTime.now(),
            ),
          )
          .then((_) {}),
    );
  }

  Future<void> _editRequirement(
    OwnedTrip trip,
    _TripData data,
    Country? suggested, [
    DestinationRequirement? old,
  ]) async {
    final values = [old?.title ?? '', old?.notes ?? ''];
    Country? country = old == null ? suggested : Countries.byIso(old.countryIso);
    var thisTripOnly = old?.tripId != null;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => _DialogFields(
        values: values,
        builder: (_, fields) {
          final title = fields[0], notes = fields[1];
          return StatefulBuilder(
            builder: (d, set) => AlertDialog(
              title: const Text('Entry requirement'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CountryField(
                      label: 'Destination',
                      value: country,
                      clearable: false,
                      onChanged: (v) => set(() => country = v),
                    ),
                    TextField(
                      controller: title,
                      decoration: const InputDecoration(
                        labelText: 'Requirement',
                        hintText: 'e.g. Passport valid 3 months after departure',
                      ),
                    ),
                    TextField(
                      controller: notes,
                      maxLines: 3,
                      decoration: const InputDecoration(labelText: 'Notes / where you checked (optional)'),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: thisTripOnly,
                      onChanged: (v) => set(() => thisTripOnly = v),
                      title: const Text('Only for this trip'),
                    ),
                    const Text(
                      'Your own notes. NOMAD doesn’t provide or check entry rules; confirm with official sources.',
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
                FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Save')),
              ],
            ),
          );
        },
      ),
    );
    final t = values[0], n = values[1];
    if (ok != true || country == null) return;
    await _run(
      () => widget.store
          .saveRequirement(
            DestinationRequirement(
              id: old?.id ?? TravelersStore.newId('req'),
              ownerId: widget.ownerId,
              countryIso: country!.iso,
              title: t,
              notes: n,
              tripId: thisTripOnly ? widget.tripId : null,
              createdAt: old?.createdAt ?? DateTime.now(),
            ),
          )
          .then((_) {}),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_TripData>(
    future: _data,
    builder: (context, snap) {
      final c = context.nomadColors;
      final data = snap.data;
      if (snap.hasError) {
        return _page(
          context,
          kicker: 'Trip',
          title: 'Trip',
          children: [
            NomadErrorCard(message: 'This trip could not be loaded.', actionLabel: 'Retry', onAction: _reload),
          ],
        );
      }
      if (data == null) return _page(context, kicker: 'Trip', title: '…', children: const [NomadSkeleton(lines: 4)]);
      final trip = data.trip;
      if (trip == null) {
        return _page(
          context,
          kicker: 'Trip',
          title: 'Not found',
          children: const [NomadNotice('This trip no longer belongs to your account.')],
        );
      }
      final country = destinationCountry(trip.destination);
      final now = DateTime.now();
      final done = data.checklist.where((i) => i.done).length;
      return _page(
        context,
        kicker: '${trip.phaseOn(now).label} · ${_day(trip.startDate)} – ${_day(trip.endDate)}',
        title: trip.title,
        children: [
          if (trip.destination.isNotEmpty)
            NomadText('${country?.flag ?? ''} ${trip.destination}'.trim(), spec: NomadTypeTokens.titleM),
          if (data.outstanding.isNotEmpty && trip.phaseOn(now) == OwnedTripPhase.upcoming) ...[
            const SizedBox(height: 8),
            NomadNotice(
              '${data.outstanding.length} entry ${data.outstanding.length == 1 ? 'requirement is' : 'requirements are'} not ticked off yet.',
              problem: true,
            ),
          ],
          NomadSection(
            title: 'Travelers (${data.people.length})',
            children: [
              if (data.people.isEmpty)
                NomadText('Nobody added yet.', spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
              for (final p in data.people)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(p.holder == DocumentHolder.traveler ? Icons.person_outline : Icons.group_outlined),
                  title: Text(p.name),
                  subtitle: Text('${p.assignment.role.label} · tap for their documents'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => p.holder == DocumentHolder.traveler
                          ? TravelerScreen(
                              store: widget.store,
                              accounts: widget.accounts,
                              ownerId: widget.ownerId,
                              travelerId: p.personId,
                            )
                          : CompanionScreen(
                              store: widget.store,
                              accounts: widget.accounts,
                              ownerId: widget.ownerId,
                              companionId: p.personId,
                              onEdit: (_) async {},
                            ),
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: 'Remove from trip',
                    icon: const Icon(Icons.remove_circle_outline),
                    onPressed: () async {
                      if (!await _confirm(
                        context,
                        'Remove ${p.name} from this trip?',
                        'Their profile and documents stay; only the trip link is removed.',
                        'Remove',
                      )) {
                        return;
                      }
                      await _run(() => widget.store.removeAssignment(widget.ownerId, p.assignment.id));
                    },
                  ),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  NomadButton.secondary(
                    label: 'Add traveler',
                    compact: true,
                    onPressed: () => _addPerson(data, companion: false),
                  ),
                  NomadButton.secondary(
                    label: 'Add companion',
                    compact: true,
                    onPressed: () => _addPerson(data, companion: true),
                  ),
                  if (data.travelers.length + data.companions.length > 0)
                    NomadButton.secondary(
                      label: 'Add everyone',
                      compact: true,
                      semanticLabel: 'Add everyone: all your travelers and companions not on this trip yet',
                      onPressed: _adding ? null : _addEveryone,
                    ),
                ],
              ),
            ],
          ),
          NomadSection(
            title: 'Entry requirements${country == null ? '' : ' · ${country.name}'}',
            children: [
              if (country == null)
                NomadText(
                  'The destination’s country isn’t recognised; choose it when adding a requirement.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkTertiary,
                ),
              if (data.requirements.isEmpty)
                NomadText('No requirements noted.', spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
              for (final r in data.requirements)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(data.outstanding.contains(r) ? Icons.error_outline : Icons.check_circle_outline),
                  title: Text(r.title),
                  subtitle: Text(
                    [
                      if (r.notes.isNotEmpty) r.notes,
                      r.tripId == null
                          ? 'Every trip to ${Countries.byIso(r.countryIso)?.name ?? r.countryIso}'
                          : 'This trip only',
                    ].join('\n'),
                  ),
                  onTap: () => _editRequirement(trip, data, country, r),
                  trailing: PopupMenuButton<String>(
                    onSelected: (v) async {
                      if (v == 'checklist') {
                        await _run(
                          () => widget.store.requirementToChecklist(widget.ownerId, r.id, widget.tripId).then((_) {}),
                          'Added to the checklist.',
                        );
                      } else if (await _confirm(context, 'Delete this requirement?', r.title, 'Delete')) {
                        await _run(() => widget.store.deleteRequirement(widget.ownerId, r.id));
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'checklist', child: Text('Add to checklist')),
                      PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ],
                  ),
                ),
              NomadButton.secondary(
                label: 'Add requirement',
                compact: true,
                onPressed: () => _editRequirement(trip, data, country),
              ),
              NomadText(
                'Requirements are your own notes, not official immigration advice.',
                spec: NomadTypeTokens.bodyS,
                color: c.inkTertiary,
              ),
            ],
          ),
          NomadSection(
            title: 'Checklist ($done/${data.checklist.length})',
            children: [
              if (data.checklist.isEmpty)
                NomadText('Nothing to prepare yet.', spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
              for (final i in data.checklist)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: i.done,
                  onChanged: (v) => _run(() => widget.store.setChecklistDone(widget.ownerId, i.id, done: v ?? false)),
                  title: Text(i.title, style: i.done ? const TextStyle(decoration: TextDecoration.lineThrough) : null),
                  subtitle: Text(
                    [
                      if (i.personId != null)
                        'For ${data.people.where((p) => p.personId == i.personId).firstOrNull?.name ?? 'someone removed from the trip'}',
                      if (i.dueOn != null) 'Due ${_day(i.dueOn!)}',
                      if (i.requirementId != null) 'From an entry requirement',
                      if (i.notes.isNotEmpty) i.notes,
                    ].join(' · '),
                  ),
                  secondary: PopupMenuButton<String>(
                    onSelected: (v) async {
                      if (v == 'edit') {
                        await _editItem(trip, data, i);
                      } else if (await _confirm(context, 'Delete this item?', i.title, 'Delete')) {
                        await _run(() => widget.store.deleteChecklistItem(widget.ownerId, i.id));
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'edit', child: Text('Edit')),
                      PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ],
                  ),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  NomadButton.secondary(label: 'Add item', compact: true, onPressed: () => _editItem(trip, data)),
                  NomadButton.secondary(
                    label: 'Add suggested items',
                    compact: true,
                    onPressed: () => _run(() async {
                      final n = await widget.store.addSuggestedChecklist(widget.ownerId, widget.tripId);
                      if (mounted) {
                        _say(context, n == 0 ? 'All suggested items are already on the list.' : 'Added $n items.');
                      }
                    }),
                  ),
                ],
              ),
            ],
          ),
        ],
      );
    },
  );
}
