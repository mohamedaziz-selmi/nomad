import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../data/care_models.dart';
import '../data/care_store.dart';
import '../data/incidents.dart';
import 'health_report.dart';
import 'prescription_sheet.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _two(int n) => n.toString().padLeft(2, '0');

/// "Today, 14:20", "Yesterday, 09:05", "28 Oct, 18:00".
String incidentWhen(DateTime t, DateTime now) {
  final day = DateUtils.dateOnly(t), today = DateUtils.dateOnly(now);
  final d = switch (today.difference(day).inDays) {
    0 => 'Today',
    1 => 'Yesterday',
    _ => '${t.day} ${_months[t.month - 1]}${t.year == now.year ? '' : ' ${t.year}'}',
  };
  return '$d, ${_two(t.hour)}:${_two(t.minute)}';
}

Future<void> openIncident(
  BuildContext context, {
  required CareStore store,
  required String userId,
  Incident? existing,
  Incident? draft,
  String? name,
  PhotoSource photos = const DevicePhotos(),
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) =>
        IncidentScreen(store: store, userId: userId, existing: existing, draft: draft, name: name, photos: photos),
  ),
);

/// "Report for a doctor (PDF)": built, saved to Downloads, opened in the
/// phone's PDF viewer. Says so when it couldn't be saved.
class ReportButton extends StatefulWidget {
  const ReportButton({
    super.key,
    required this.store,
    required this.userId,
    required this.incidents,
    this.name,
    this.label = 'Report for a doctor (PDF)',
    this.clock = DateTime.now,
  });

  final CareStore store;
  final String userId;
  final List<Incident> Function() incidents;
  final String? name;
  final String label;
  final DateTime Function() clock;

  @override
  State<ReportButton> createState() => _ReportButtonState();
}

class _ReportButtonState extends State<ReportButton> {
  bool _busy = false;

  Future<void> _make() async {
    setState(() => _busy = true);
    final now = widget.clock();
    final pdf = await buildHealthReport(
      store: widget.store,
      userId: widget.userId,
      incidents: widget.incidents(),
      now: now,
      name: widget.name,
    );
    final where = await saveHealthReport(pdf, now);
    if (!mounted) return;
    setState(() => _busy = false);
    if (where == null) {
      await showNomadDialog<void>(
        context: context,
        title: "The report wasn't saved",
        body: 'This phone did not let NOMAD write to Downloads. Try again, or show the doctor the journal here.',
        primaryLabel: 'OK',
        onPrimary: () {},
      );
    } else {
      NomadHaptics.done();
    }
  }

  @override
  Widget build(BuildContext context) =>
      NomadButton.secondary(label: widget.label, expand: true, loading: _busy, onPressed: () => unawaited(_make()));
}

/// One incident in the health journal: what happened, a check for warning
/// signs as it's written, when and where, what was done, photos. Saved on
/// this phone only. Decision support, never a diagnosis (cahier FR-25, FR-30).
class IncidentScreen extends StatefulWidget {
  const IncidentScreen({
    super.key,
    required this.store,
    required this.userId,
    this.existing,
    this.draft,
    this.name,
    this.photos = const DevicePhotos(),
    this.clock = DateTime.now,
  });

  final CareStore store;
  final String userId;
  final Incident? existing;

  /// On the report for a doctor (null: signed in offline, no name).
  final String? name;

  /// A new record's first answers (from Iroh), for the person to check and save.
  final Incident? draft;
  final PhotoSource photos;
  final DateTime Function() clock;

  @override
  State<IncidentScreen> createState() => _IncidentScreenState();
}

class _IncidentScreenState extends State<IncidentScreen> {
  late final _id = widget.existing?.id ?? widget.draft?.id ?? widget.store.newId();
  late final Incident? _from = widget.existing ?? widget.draft;
  late final _title = TextEditingController(text: _from?.title);
  late final _symptoms = TextEditingController(text: _from?.symptoms);
  late final _treatment = TextEditingController(text: _from?.treatment);
  late final _notes = TextEditingController(text: _from?.notes);
  late final _place = TextEditingController(text: _from?.place);
  late DateTime _when = _from?.happenedAt ?? widget.clock();
  late Severity _severity = _from?.severity ?? Severity.mild;
  late IncidentStatus _status = _from?.status ?? IncidentStatus.ongoing;
  late ({double latitude, double longitude})? _at = switch (widget.existing) {
    Incident(:final latitude?, :final longitude?) => (latitude: latitude, longitude: longitude),
    _ => null,
  };

  /// Photos added before the first save.
  final _pending = <Uint8List>[];
  final _form = GlobalKey<FormState>();
  AutovalidateMode _check = AutovalidateMode.disabled;
  bool _locating = false, _busy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    for (final c in [_title, _symptoms, _notes]) {
      c.addListener(_reassess);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A new record starts with the country the phone is in.
    if (widget.existing == null && _place.text.isEmpty) {
      _place.text = ShellHost.maybeOf(context)?.whereabouts.countryName ?? '';
    }
  }

  @override
  void dispose() {
    for (final c in [_title, _symptoms, _treatment, _notes, _place]) {
      c.dispose();
    }
    super.dispose();
  }

  RiskReading? _lastRisk;

  void _reassess() {
    final now = _assess();
    if (now.risk != _lastRisk?.risk || now.reasons.join() != _lastRisk?.reasons.join()) setState(() {});
  }

  Incident get _draft {
    String? clean(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    final now = widget.clock();
    return Incident(
      id: _id,
      userId: widget.userId,
      title: _title.text.trim(),
      happenedAt: _when,
      symptoms: clean(_symptoms),
      notes: clean(_notes),
      severity: _severity,
      treatment: clean(_treatment),
      status: _status,
      latitude: _at?.latitude,
      longitude: _at?.longitude,
      place: clean(_place),
      createdAt: widget.existing?.createdAt ?? now,
      updatedAt: now,
    );
  }

  RiskReading _assess() => assessIncident(_draft, widget.store.recordFor(widget.userId));

  Future<void> _pickWhen() async {
    final today = DateUtils.dateOnly(widget.clock());
    final d = await showNomadDateRangeSheet(
      context: context,
      today: today,
      title: 'Which day?',
      start: DateUtils.dateOnly(_when),
      range: false,
      firstDate: today.subtract(const Duration(days: 365 * 3)),
      lastDate: today,
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_when),
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (!mounted) return;
    final time = t ?? TimeOfDay.fromDateTime(_when);
    setState(() => _when = DateTime(d.start.year, d.start.month, d.start.day, time.hour, time.minute));
  }

  Future<void> _locate() async {
    final host = ShellHost.maybeOf(context);
    setState(() {
      _locating = true;
      _problem = null;
    });
    final at = await host?.locate();
    if (!mounted) return;
    setState(() {
      _locating = false;
      _at = at ?? _at;
      if (at == null) _problem = "The phone couldn't say where you are. Location may be off or not allowed.";
    });
  }

  Future<void> _addPhoto(Future<Uint8List?> Function() from) async {
    Uint8List? bytes;
    try {
      bytes = await from();
    } on PlatformException catch (e) {
      if (mounted) setState(() => _problem = 'No photo (${e.message ?? e.code}).');
    }
    if (bytes == null || !mounted) return;
    if (widget.existing == null) {
      setState(() => _pending.add(bytes!));
    } else {
      await widget.store.addPhoto(widget.existing!, bytes);
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) {
      setState(() => _check = AutovalidateMode.onUserInteraction);
      return;
    }
    setState(() => _busy = true);
    final i = _draft;
    await widget.store.saveIncident(i);
    for (final p in _pending) {
      await widget.store.addPhoto(i, p);
    }
    NomadHaptics.done();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    var confirmed = false;
    await showNomadDialog<void>(
      context: context,
      title: 'Delete "${widget.existing!.title}"?',
      body: 'It is removed from this phone, with its photos.',
      primaryLabel: 'Delete',
      secondaryLabel: 'Keep',
      onPrimary: () => confirmed = true,
    );
    if (!confirmed) return;
    await widget.store.deleteIncident(_id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    final host = ShellHost.maybeOf(context);
    final risk = _lastRisk = _assess();
    final now = widget.clock();
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: NomadText(text, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
    );

    return DockKit(
      child: Material(
        color: c.surfaceGround,
        child: Form(
          key: _form,
          autovalidateMode: _check,
          child: ListenableBuilder(
            listenable: widget.store,
            builder: (context, _) => CustomScrollView(
              slivers: [
                NomadSliverAppBar(
                  kicker: 'Care · health journal',
                  title: widget.existing == null ? 'Something that happened' : widget.existing!.title,
                  backLabel: 'Care',
                  onBack: () => Navigator.of(context).maybePop(),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(m, 4, m, 40 + MediaQuery.paddingOf(context).bottom),
                  sliver: SliverList.list(
                    children: [
                      NomadText(
                        'For you and a doctor later: what happened, when, where, what was done. On this phone only.',
                        spec: NomadTypeTokens.bodyS,
                        color: c.inkSecondary,
                      ),
                      NomadSection(
                        title: 'What happened',
                        children: [
                          const SizedBox(height: 4),
                          NomadTextField(
                            label: 'In a few words',
                            controller: _title,
                            hint: 'Fell on the stairs, fever, allergic reaction',
                            validator: (v) => (v ?? '').trim().isEmpty ? 'Say what happened, in a few words.' : null,
                            textCapitalization: TextCapitalization.sentences,
                            textInputAction: TextInputAction.next,
                          ),
                          const SizedBox(height: 12),
                          NomadTextField(
                            label: 'How you feel',
                            controller: _symptoms,
                            hint: 'Swollen ankle, can walk but it hurts',
                            helper: 'Optional. What you notice, in your own words.',
                            textCapitalization: TextCapitalization.sentences,
                            minLines: 2,
                            maxLines: 5,
                          ),
                          label('How bad is it?'),
                          NomadChoiceRow<Severity>(
                            value: _severity,
                            options: [for (final s in Severity.values) (s, s.label)],
                            onChanged: (s) => setState(() => _severity = s),
                          ),
                          if (risk.risk != IncidentRisk.low) ...[
                            const SizedBox(height: 14),
                            _RiskCard(reading: risk, host: host),
                          ],
                        ],
                      ),
                      NomadSection(
                        title: 'When and where',
                        children: [
                          _Line(
                            title: 'When',
                            value: incidentWhen(_when, now),
                            action: 'Change',
                            onAction: () => unawaited(_pickWhen()),
                          ),
                          _Line(
                            title: 'Where',
                            value: _at == null
                                ? 'Not recorded'
                                : 'Near ${_at!.latitude.toStringAsFixed(5)}, ${_at!.longitude.toStringAsFixed(5)}',
                            action: _at == null ? 'Add where I am' : 'Remove',
                            busy: _locating,
                            onAction: host == null
                                ? null
                                : () => _at == null ? unawaited(_locate()) : setState(() => _at = null),
                          ),
                          if (_problem case final p?) ...[const SizedBox(height: 8), NomadNotice(p, problem: true)],
                          const SizedBox(height: 12),
                          NomadTextField(
                            label: 'Place',
                            controller: _place,
                            hint: 'Lisbon, Portugal',
                            helper: 'Optional. A town, a hotel, a trail.',
                            textCapitalization: TextCapitalization.words,
                          ),
                        ],
                      ),
                      NomadSection(
                        title: 'What was done',
                        children: [
                          const SizedBox(height: 4),
                          NomadTextField(
                            label: 'Treatment',
                            controller: _treatment,
                            hint: 'Ice and rest; seen at the pharmacy',
                            helper: 'Optional. Medicines taken, where you were seen.',
                            textCapitalization: TextCapitalization.sentences,
                            minLines: 2,
                            maxLines: 5,
                          ),
                          label('Now'),
                          NomadChoiceRow<IncidentStatus>(
                            value: _status,
                            options: [for (final s in IncidentStatus.values) (s, s.label)],
                            onChanged: (s) => setState(() => _status = s),
                          ),
                        ],
                      ),
                      NomadSection(
                        title: 'Photos',
                        children: [
                          const SizedBox(height: 4),
                          _Photos(
                            store: widget.store,
                            incidentId: widget.existing?.id,
                            pending: _pending,
                            onRemovePending: (i) => setState(() => _pending.removeAt(i)),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              NomadButton.secondary(
                                label: 'Take a photo',
                                compact: true,
                                onPressed: () => unawaited(_addPhoto(widget.photos.take)),
                              ),
                              NomadButton.ghost(
                                label: 'Choose one',
                                compact: true,
                                onPressed: () => unawaited(_addPhoto(widget.photos.choose)),
                              ),
                            ],
                          ),
                        ],
                      ),
                      NomadSection(
                        title: 'Notes',
                        children: [
                          const SizedBox(height: 4),
                          NomadTextField(
                            label: 'Anything else',
                            controller: _notes,
                            hint: 'The doctor said to come back if…',
                            textCapitalization: TextCapitalization.sentences,
                            minLines: 2,
                            maxLines: 6,
                          ),
                        ],
                      ),
                      const SizedBox(height: 28),
                      NomadButton(
                        label: widget.existing == null ? 'Save' : 'Save changes',
                        expand: true,
                        loading: _busy,
                        onPressed: () => unawaited(_save()),
                      ),
                      if (widget.existing != null) ...[
                        const SizedBox(height: 8),
                        ReportButton(
                          store: widget.store,
                          userId: widget.userId,
                          name: widget.name,
                          incidents: () => [?widget.store.incidentById(_id)],
                        ),
                        const SizedBox(height: 8),
                        NomadButton(
                          label: 'Delete',
                          variant: NomadButtonVariant.destructive,
                          expand: true,
                          onPressed: () => unawaited(_delete()),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What the warning-sign check found, and what to do about it now.
class _RiskCard extends StatelessWidget {
  const _RiskCard({required this.reading, required this.host});

  final RiskReading reading;
  final ShellHost? host;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final urgent = reading.risk == IncidentRisk.urgent;
    final number = host?.whereabouts.emergencyNumber;
    final reasons = reading.reasons.join(', ');
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: urgent ? c.signalSos.withValues(alpha: 0.12) : c.surfaceCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: urgent ? c.signalSos : c.lineHairline, width: urgent ? 1.5 : 1),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NomadText(
                urgent ? 'This can be serious' : 'Keep an eye on it',
                spec: NomadTypeTokens.titleM,
                color: urgent ? c.signalSos : c.inkPrimary,
              ),
              const SizedBox(height: 4),
              NomadText(
                urgent
                    ? 'You wrote about $reasons. Call ${number ?? 'the emergency number'} now, or open SOS.'
                    : 'See a pharmacist or a doctor if it gets worse or does not get better${reasons.isEmpty ? '' : ' ($reasons)'}.',
                spec: NomadTypeTokens.bodyM,
              ),
              if (host case final h?) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (urgent)
                      NomadButton(
                        label: 'Open SOS',
                        variant: NomadButtonVariant.destructive,
                        compact: true,
                        onPressed: h.openEmergency,
                      ),
                    NomadButton.secondary(
                      label: 'Hospitals nearby',
                      compact: true,
                      onPressed: () => unawaited(h.openMap('hospital')),
                    ),
                    if (!urgent)
                      NomadButton.ghost(
                        label: 'Pharmacies nearby',
                        compact: true,
                        onPressed: () => unawaited(h.openMap('pharmacy')),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              NomadText(
                'NOMAD looks for warning signs in what you write. It is not a diagnosis.',
                spec: NomadTypeTokens.bodyS,
                color: c.inkSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "When · Today, 14:20 · Change".
class _Line extends StatelessWidget {
  const _Line({required this.title, required this.value, required this.action, this.onAction, this.busy = false});

  final String title, value, action;
  final VoidCallback? onAction;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NomadText(title, spec: NomadTypeTokens.titleM),
                  NomadText(value, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                ],
              ),
            ),
            if (onAction != null) NomadButton.ghost(label: action, compact: true, loading: busy, onPressed: onAction),
          ],
        ),
      ),
    );
  }
}

/// The incident's photos (saved ones load from the database) and those
/// waiting for the first save.
class _Photos extends StatelessWidget {
  const _Photos({required this.store, required this.incidentId, required this.pending, required this.onRemovePending});

  final CareStore store;
  final String? incidentId;
  final List<Uint8List> pending;
  final void Function(int index) onRemovePending;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final saved = incidentId == null ? const <String>[] : store.photoIds(incidentId!);
    if (saved.isEmpty && pending.isEmpty) {
      return NomadText(
        'A rash, a wound, a swelling: a photo shows a doctor how it looked.',
        spec: NomadTypeTokens.bodyS,
        color: c.inkTertiary,
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (n, id) in saved.indexed)
          _Thumb(
            image: FutureBuilder(future: store.photo(id), builder: (_, s) => _image(s.data)),
            label: 'Photo ${n + 1}',
            onRemove: () => unawaited(store.deletePhoto(incidentId!, id)),
          ),
        for (final (i, bytes) in pending.indexed)
          _Thumb(image: _image(bytes), label: 'Photo ${saved.length + i + 1}', onRemove: () => onRemovePending(i)),
      ],
    );
  }

  static Widget _image(Uint8List? bytes) => bytes == null
      ? const SizedBox.shrink()
      : Image.memory(bytes, fit: BoxFit.cover, cacheWidth: 300, gaplessPlayback: true);
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.image, required this.label, required this.onRemove});

  final Widget image;
  final String label;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Semantics(
      image: true,
      label: label,
      child: SizedBox.square(
        dimension: 96,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ColoredBox(color: c.surfaceSunken, child: image),
            ),
            Positioned(
              top: 2,
              right: 2,
              child: IconButton.filledTonal(
                visualDensity: VisualDensity.compact,
                tooltip: 'Remove ${label.toLowerCase()}',
                onPressed: onRemove,
                icon: const NomadIcon(NomadGlyphs.close, size: 14),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Every incident, the latest first.
class HealthJournalScreen extends StatelessWidget {
  const HealthJournalScreen({
    super.key,
    required this.store,
    required this.userId,
    this.name,
    this.clock = DateTime.now,
  });

  final CareStore store;
  final String userId;
  final String? name;
  final DateTime Function() clock;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    return DockKit(
      child: Material(
        color: c.surfaceGround,
        child: ListenableBuilder(
          listenable: store,
          builder: (context, _) {
            final all = store.incidentsFor(userId);
            return CustomScrollView(
              slivers: [
                NomadSliverAppBar(
                  kicker: 'Care',
                  title: 'Health journal',
                  backLabel: 'Care',
                  onBack: () => Navigator.of(context).maybePop(),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(m, 4, m, 40 + MediaQuery.paddingOf(context).bottom),
                  sliver: SliverList.list(
                    children: [
                      for (final i in all)
                        NomadLinkRow(
                          title: i.title,
                          value: [
                            incidentWhen(i.happenedAt, clock()),
                            i.severity.label,
                            i.status.label,
                            ?i.place,
                          ].join(' · '),
                          onTap: () =>
                              unawaited(openIncident(context, store: store, userId: userId, existing: i, name: name)),
                        ),
                      if (all.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        ReportButton(
                          store: store,
                          userId: userId,
                          name: name,
                          label: 'The whole journal, for a doctor (PDF)',
                          incidents: () => store.incidentsFor(userId),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
