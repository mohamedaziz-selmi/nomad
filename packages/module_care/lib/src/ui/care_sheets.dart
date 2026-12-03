import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../data/care_models.dart';
import '../data/care_store.dart';
import '../data/medicine_guard.dart';
import '../data/medicine_times.dart';
import '../reminders.dart';

final _phone = RegExp(r'^\+?[0-9][0-9 ().-]{5,19}$');

String? _clean(String v) => v.trim().isEmpty ? null : v.trim();

/// Title, one sentence, then the form.
class _SheetBody extends StatelessWidget {
  const _SheetBody({required this.title, required this.sentence, required this.children});

  final String title;
  final String sentence;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    return ListView(
      shrinkWrap: true,
      padding: EdgeInsets.fromLTRB(m, 8, m, 24),
      children: [
        Semantics(header: true, child: NomadText(title, spec: NomadTypeTokens.displayS)),
        const SizedBox(height: 4),
        NomadText(sentence, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
        const SizedBox(height: 20),
        ...children,
      ],
    );
  }
}

/// Asks before deleting; resolves to true when confirmed.
Future<bool> _confirmDelete(BuildContext context, String what) async {
  var confirmed = false;
  await showNomadDialog<void>(
    context: context,
    title: 'Delete $what?',
    body: 'It is removed from this phone.',
    primaryLabel: 'Delete',
    secondaryLabel: 'Keep',
    onPrimary: () => confirmed = true,
  );
  return confirmed;
}

// Contact ----------------------------------------------------------------------

Future<void> showContactSheet(
  BuildContext context, {
  required CareStore store,
  required String userId,
  CareContact? existing,
}) => showNomadSheet<void>(
  context: context,
  builder: (_) => _ContactSheet(store: store, userId: userId, existing: existing),
);

class _ContactSheet extends StatefulWidget {
  const _ContactSheet({required this.store, required this.userId, this.existing});

  final CareStore store;
  final String userId;
  final CareContact? existing;

  @override
  State<_ContactSheet> createState() => _ContactSheetState();
}

class _ContactSheetState extends State<_ContactSheet> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _relation = TextEditingController(text: widget.existing?.relation);
  late final _phoneField = TextEditingController(text: widget.existing?.phone);
  late bool _primary = widget.existing?.primary ?? false;
  final _form = GlobalKey<FormState>();
  AutovalidateMode _check = AutovalidateMode.disabled;
  bool _busy = false;

  bool get _onlyOne {
    final mine = widget.store.recordFor(widget.userId).contacts;
    return mine.isEmpty || (mine.length == 1 && mine.single.id == widget.existing?.id);
  }

  @override
  void dispose() {
    _name.dispose();
    _relation.dispose();
    _phoneField.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) {
      setState(() => _check = AutovalidateMode.onUserInteraction);
      return;
    }
    setState(() => _busy = true);
    final e = widget.existing;
    await widget.store.saveContact(
      CareContact(
        id: e?.id ?? widget.store.newId(),
        userId: widget.userId,
        name: _name.text.trim(),
        relation: _clean(_relation.text),
        phone: _phoneField.text.trim(),
        primary: _primary,
        createdAt: e?.createdAt ?? DateTime.now(),
      ),
    );
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    if (!await _confirmDelete(context, widget.existing!.name)) return;
    await widget.store.deleteContact(widget.existing!.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Form(
      key: _form,
      autovalidateMode: _check,
      child: _SheetBody(
        title: widget.existing == null ? 'Add a contact' : 'Edit contact',
        sentence: 'The primary contact is the one the SOS screen offers to call and text.',
        children: [
          NomadTextField(
            label: 'Name',
            controller: _name,
            validator: (v) => (v ?? '').trim().isEmpty ? 'Enter their name.' : null,
            hint: 'Sami Ben Salah',
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 16),
          NomadTextField(
            label: 'Relation',
            controller: _relation,
            hint: 'Brother',
            helper: 'Optional. Helps a responder know who they are calling.',
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 16),
          NomadTextField(
            label: 'Phone',
            controller: _phoneField,
            validator: (v) {
              final p = (v ?? '').trim();
              if (p.isEmpty) return 'Enter their phone number.';
              return _phone.hasMatch(p) ? null : 'Enter a number like +216 55 000 418.';
            },
            hint: '+216 55 000 418',
            helper: 'With the country code, so it works abroad.',
            keyboardType: TextInputType.phone,
            monospace: true,
            textInputAction: TextInputAction.done,
          ),
          const SizedBox(height: 12),
          MergeSemantics(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const NomadText('Primary contact', spec: NomadTypeTokens.titleM),
                      NomadText(
                        _onlyOne ? 'Your only contact is always the primary one.' : 'Called first from the SOS screen.',
                        spec: NomadTypeTokens.bodyS,
                        color: c.inkSecondary,
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _primary || _onlyOne,
                  activeTrackColor: c.accentMeadow,
                  onChanged: _onlyOne ? null : (v) => setState(() => _primary = v),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          NomadButton(label: 'Save contact', expand: true, loading: _busy, onPressed: () => unawaited(_save())),
          if (widget.existing != null) ...[
            const SizedBox(height: 8),
            NomadButton(
              label: 'Delete contact',
              variant: NomadButtonVariant.destructive,
              expand: true,
              onPressed: () => unawaited(_delete()),
            ),
          ],
        ],
      ),
    );
  }
}

// Medicine ---------------------------------------------------------------------

Future<void> showMedicationSheet(
  BuildContext context, {
  required CareStore store,
  required String userId,
  Medication? existing,
  Reminders reminders = const DeviceReminders(),
}) => showNomadSheet<void>(
  context: context,
  expand: true,
  builder: (_) => _MedicationSheet(store: store, userId: userId, existing: existing, reminders: reminders),
);

class _MedicationSheet extends StatefulWidget {
  const _MedicationSheet({required this.store, required this.userId, required this.reminders, this.existing});

  final CareStore store;
  final String userId;
  final Medication? existing;
  final Reminders reminders;

  @override
  State<_MedicationSheet> createState() => _MedicationSheetState();
}

class _MedicationSheetState extends State<_MedicationSheet> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _dose = TextEditingController(text: widget.existing?.dose);
  late final _schedule = TextEditingController(text: widget.existing?.schedule);
  late final _reason = TextEditingController(text: widget.existing?.reason);
  late final _ingredient = TextEditingController(text: widget.existing?.ingredient);
  final _form = GlobalKey<FormState>();
  AutovalidateMode _check = AutovalidateMode.disabled;
  bool _busy = false;

  static DateTime get _today => DateUtils.dateOnly(DateTime.now());
  late List<String> _times = [...?widget.existing?.times];
  late DateTime _start = widget.existing?.startDate ?? _today;
  late DateTime? _end = widget.existing?.endDate;
  late bool _asNeeded = widget.existing?.asNeeded ?? false;
  late bool _remind = widget.existing?.remind ?? false;
  String? _remindProblem;

  /// The times follow "When" until the person sets them themselves.
  late bool _timesSetByHand = widget.existing?.times.isNotEmpty ?? false;

  static const _whens = ['Every morning', 'Twice a day', '3 times a day', 'At night', 'When needed'];

  @override
  void initState() {
    super.initState();
    _schedule.addListener(_guess);
    // The allergy and duplicate check follows what is typed.
    _name.addListener(_recheck);
    _ingredient.addListener(_recheck);
    // Added before medicines had times: read them from its "When", counted
    // from the day it was added.
    if (widget.existing case final e? when e.times.isEmpty && !e.asNeeded && e.startDate == null) {
      _start = DateUtils.dateOnly(e.createdAt);
      final g = guessSchedule(e.schedule, start: _start);
      _times = g.times;
      _asNeeded = g.asNeeded;
      _end = g.endDate;
    }
  }

  void _recheck() {
    if (mounted) setState(() {});
  }

  void _guess() {
    if (_timesSetByHand) return;
    final g = guessSchedule(_schedule.text, start: _start);
    final end = g.endDate;
    if (g.times.join() == _times.join() && g.asNeeded == _asNeeded && (end == null || end == _end)) return;
    setState(() {
      _times = g.times;
      _asNeeded = g.asNeeded;
      if (end != null) _end = end;
    });
  }

  Future<void> _pickTime([int? index]) async {
    final current = index == null ? null : _times[index].split(':').map(int.parse).toList();
    final t = await showTimePicker(
      context: context,
      initialTime: current == null
          ? const TimeOfDay(hour: 8, minute: 0)
          : TimeOfDay(hour: current[0], minute: current[1]),
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (t == null || !mounted) return;
    final hm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    setState(() {
      _timesSetByHand = true;
      final next = [..._times];
      if (index == null) {
        next.add(hm);
      } else {
        next[index] = hm;
      }
      _times = next.toSet().toList()..sort();
    });
  }

  Future<void> _pickDays() async {
    final r = await showNomadDateRangeSheet(
      context: context,
      today: _today,
      title: 'Which days?',
      start: _start,
      end: _end,
      firstDate: _today.subtract(const Duration(days: 365)),
    );
    if (r != null && mounted) {
      setState(() {
        _start = r.start;
        _end = r.end == r.start && _end == null ? null : r.end;
      });
    }
  }

  Future<void> _setRemind(bool on) async {
    if (!on) return setState(() => _remind = false);
    final ok = await widget.reminders.allowed() || await widget.reminders.ask();
    if (!mounted) return;
    setState(() {
      _remind = ok;
      _remindProblem = ok
          ? null
          : "Notifications are off for NOMAD. Turn them on in the phone's settings, then try again.";
    });
  }

  @override
  void dispose() {
    _schedule.removeListener(_guess);
    _name.dispose();
    _dose.dispose();
    _schedule.dispose();
    _reason.dispose();
    _ingredient.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) {
      setState(() => _check = AutovalidateMode.onUserInteraction);
      return;
    }
    setState(() => _busy = true);
    final e = widget.existing;
    await widget.store.saveMedication(
      Medication(
        id: e?.id ?? widget.store.newId(),
        userId: widget.userId,
        name: _name.text.trim(),
        dose: _clean(_dose.text),
        schedule: _clean(_schedule.text),
        reason: _clean(_reason.text),
        ingredient: _clean(_ingredient.text),
        times: _asNeeded ? const [] : _times,
        startDate: _start,
        endDate: _end,
        asNeeded: _asNeeded,
        remind: _remind && !_asNeeded && _times.isNotEmpty,
        homeZone: e?.homeZone,
        createdAt: e?.createdAt ?? DateTime.now(),
      ),
    );
    NomadHaptics.done();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    if (!await _confirmDelete(context, widget.existing!.name)) return;
    await widget.store.deleteMedication(widget.existing!.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    String day(DateTime d) => d == _today ? 'today' : '${d.day} ${months[d.month - 1]}';
    final days = _end == null ? 'From ${day(_start)}, ongoing' : 'From ${day(_start)} until ${day(_end!)}';
    return Form(
      key: _form,
      autovalidateMode: _check,
      child: _SheetBody(
        title: widget.existing == null ? 'Add a medicine' : 'Edit medicine',
        sentence: 'Listed on your medical card, so a doctor abroad knows what you take.',
        children: [
          NomadTextField(
            label: 'Medicine',
            controller: _name,
            validator: (v) => (v ?? '').trim().isEmpty ? 'Enter the medicine.' : null,
            hint: 'Ventolin',
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 16),
          NomadTextField(
            label: 'Dose',
            controller: _dose,
            hint: '100 µg, 2 puffs',
            helper: 'Optional.',
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 16),
          NomadTextField(
            label: 'When',
            controller: _schedule,
            hint: 'When needed',
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final w in _whens)
                NomadButton.secondary(label: w, compact: true, onPressed: () => setState(() => _schedule.text = w)),
            ],
          ),
          if (!_asNeeded) ...[
            const SizedBox(height: 20),
            const NomadText('Times', spec: NomadTypeTokens.titleM),
            NomadText(
              _times.isEmpty
                  ? 'When to take it each day. Add one, or pick from "When" above.'
                  : 'Tap a time to change it.',
              spec: NomadTypeTokens.bodyS,
              color: c.inkSecondary,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final (i, t) in _times.indexed)
                  _TimeChip(
                    time: t,
                    onTap: () => unawaited(_pickTime(i)),
                    onRemove: () => setState(() {
                      _timesSetByHand = true;
                      _times = [..._times]..removeAt(i);
                    }),
                  ),
                NomadButton.ghost(
                  label: 'Add a time',
                  icon: NomadGlyphs.clock,
                  compact: true,
                  onPressed: () => unawaited(_pickTime()),
                ),
              ],
            ),
            const SizedBox(height: 16),
            MergeSemantics(
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const NomadText('Days', spec: NomadTypeTokens.titleM),
                        NomadText(days, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                      ],
                    ),
                  ),
                  if (_end != null)
                    NomadButton.ghost(label: 'Ongoing', compact: true, onPressed: () => setState(() => _end = null)),
                  NomadButton.ghost(label: 'Change', compact: true, onPressed: () => unawaited(_pickDays())),
                ],
              ),
            ),
            const SizedBox(height: 8),
            MergeSemantics(
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const NomadText('Remind me', spec: NomadTypeTokens.titleM),
                        NomadText(
                          _times.isEmpty
                              ? 'Add a time first.'
                              : 'A notification at each time, with "Taken" to tick it off.',
                          spec: NomadTypeTokens.bodyS,
                          color: c.inkSecondary,
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: _remind && _times.isNotEmpty,
                    activeTrackColor: c.accentMeadow,
                    onChanged: _times.isEmpty ? null : (v) => unawaited(_setRemind(v)),
                  ),
                ],
              ),
            ),
            if (_remindProblem case final p?) ...[const SizedBox(height: 8), NomadNotice(p, problem: true)],
          ],
          const SizedBox(height: 16),
          NomadTextField(
            label: 'Active ingredient',
            controller: _ingredient,
            hint: 'Salbutamol',
            helper: 'Optional. The same medicine has other brand names abroad; this name is the same everywhere.',
            textInputAction: TextInputAction.next,
          ),
          for (final w in checkMedicine(
            name: _name.text,
            ingredient: _ingredient.text,
            card: widget.store.recordFor(widget.userId),
            replacingId: widget.existing?.id,
          )) ...[
            const SizedBox(height: 8),
            NomadNotice('${w.text} Check with a pharmacist or doctor.', problem: w.allergy),
          ],
          const SizedBox(height: 16),
          NomadTextField(
            label: 'For',
            controller: _reason,
            hint: 'Asthma',
            helper: 'Optional.',
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
          ),
          const SizedBox(height: 24),
          NomadButton(label: 'Save medicine', expand: true, loading: _busy, onPressed: () => unawaited(_save())),
          if (widget.existing != null) ...[
            const SizedBox(height: 8),
            NomadButton(
              label: 'Delete medicine',
              variant: NomadButtonVariant.destructive,
              expand: true,
              onPressed: () => unawaited(_delete()),
            ),
          ],
        ],
      ),
    );
  }
}

/// One daily time: tap to change it, x to remove it.
class _TimeChip extends StatelessWidget {
  const _TimeChip({required this.time, required this.onTap, required this.onRemove});

  final String time;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Material(
      color: c.surfaceRaised,
      shape: StadiumBorder(side: BorderSide(color: c.lineHairline)),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
              child: Semantics(
                button: true,
                label: 'At $time. Change',
                excludeSemantics: true,
                child: NomadText(time, spec: NomadTypeTokens.titleM),
              ),
            ),
          ),
          IconButton(
            onPressed: onRemove,
            visualDensity: VisualDensity.compact,
            tooltip: 'Remove $time',
            icon: NomadIcon(NomadGlyphs.close, size: 16, color: c.inkSecondary),
          ),
        ],
      ),
    );
  }
}
