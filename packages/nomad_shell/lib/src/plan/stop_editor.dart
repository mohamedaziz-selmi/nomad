import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../journey/journey_format.dart';
import '../services/shell_services.dart';
import 'plan_store.dart';

/// Add or edit a stop on the Journey line. Saved on this phone.
Future<void> showStopEditor(BuildContext context, {PlanStop? existing}) {
  final scope = ShellScope.of(context);
  return showNomadSheet<void>(
    context: context,
    expand: true,
    builder: (_) => _StopEditor(store: scope.plan, existing: existing, today: scope.services.clock()),
  );
}

class _StopEditor extends StatefulWidget {
  const _StopEditor({required this.store, required this.today, this.existing});

  final PlanStore store;
  final PlanStop? existing;
  final DateTime today;

  @override
  State<_StopEditor> createState() => _StopEditorState();
}

class _StopEditorState extends State<_StopEditor> {
  late final _title = TextEditingController(text: widget.existing?.title);
  late final _place = TextEditingController(text: widget.existing?.place ?? _lastPlace());
  late final _note = TextEditingController(text: widget.existing?.note);
  late PlanKind _kind = widget.existing?.kind ?? PlanKind.visit;
  late bool _noDate = widget.existing != null && widget.existing!.day == null;
  late DateTime _day = widget.existing?.day ?? JourneyFormat.dayOf(widget.today);
  late TimeOfDay? _start = widget.existing?.start;
  late TimeOfDay? _end = widget.existing?.end;
  String? _titleErr;
  final _titleKey = GlobalKey();
  final _titleFocus = FocusNode();

  /// New stops usually happen in the same city as the last one.
  String? _lastPlace() {
    final withPlace = widget.store.stops.where((s) => s.place != null).toList();
    return withPlace.isEmpty ? null : withPlace.last.place;
  }

  @override
  void dispose() {
    _title.dispose();
    _place.dispose();
    _note.dispose();
    _titleFocus.dispose();
    super.dispose();
  }

  Future<void> _pickDay() async {
    final r = await showNomadDateRangeSheet(
      context: context,
      today: widget.today,
      title: 'Which day?',
      start: _day,
      range: false,
    );
    if (r != null && mounted) setState(() => _day = r.start);
  }

  Future<TimeOfDay?> _pickTime(TimeOfDay initial) => showTimePicker(
    context: context,
    initialTime: initial,
    builder: (context, child) =>
        MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
  );

  Future<void> _pickStart() async {
    final t = await _pickTime(_start ?? const TimeOfDay(hour: 10, minute: 0));
    if (t != null && mounted) setState(() => _start = t);
  }

  Future<void> _pickEnd() async {
    final s = _start ?? const TimeOfDay(hour: 10, minute: 0);
    final t = await _pickTime(_end ?? TimeOfDay(hour: (s.hour + 1) % 24, minute: s.minute));
    if (t != null && mounted) {
      setState(() {
        _start ??= s;
        _end = t;
      });
    }
  }

  String _fmt(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  void _save() {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _titleErr = 'Give the stop a name.');
      // The button is at the bottom; bring the field (and its message) back into view.
      final ctx = _titleKey.currentContext;
      if (ctx != null) unawaited(Scrollable.ensureVisible(ctx, alignment: 0.2));
      _titleFocus.requestFocus();
      return;
    }
    String? clean(String v) => v.trim().isEmpty ? null : v.trim();
    widget.store.save(
      PlanStop(
        id: widget.existing?.id ?? widget.store.newId(),
        title: title,
        place: clean(_place.text),
        day: _noDate ? null : _day,
        start: _noDate ? null : _start,
        end: _noDate || _start == null ? null : _end,
        kind: _kind,
        note: clean(_note.text),
      ),
    );
    Navigator.of(context).pop();
  }

  Future<void> _delete() => showNomadDialog<void>(
    context: context,
    title: 'Delete this stop?',
    body: '${widget.existing!.title} leaves your line. This only removes what you added here.',
    primaryLabel: 'Delete',
    secondaryLabel: 'Keep',
    onPrimary: () {
      widget.store.delete(widget.existing!.id);
      Navigator.of(context).pop();
    },
  );

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    final editing = widget.existing != null;
    final overnight =
        _start != null && _end != null && (_end!.hour * 60 + _end!.minute) <= (_start!.hour * 60 + _start!.minute);

    Widget section(String label, Widget child) => Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NomadText(label, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );

    return ListView(
      padding: EdgeInsets.fromLTRB(m, 8, m, 24),
      children: [
        Semantics(header: true, child: NomadText(editing ? 'Edit stop' : 'Add a stop', spec: NomadTypeTokens.displayS)),
        const SizedBox(height: 4),
        NomadText(
          'Stops build your journey line. Saved on this phone, works offline.',
          spec: NomadTypeTokens.bodyS,
          color: c.inkSecondary,
        ),
        const SizedBox(height: 18),
        NomadTextField(
          key: _titleKey,
          label: 'What',
          controller: _title,
          focusNode: _titleFocus,
          hint: 'Alfama walking tour',
          error: _titleErr,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.next,
          onChanged: (_) {
            if (_titleErr != null) setState(() => _titleErr = null);
          },
        ),
        const SizedBox(height: 16),
        NomadTextField(
          label: 'City',
          controller: _place,
          hint: 'Lisbon',
          helper: 'Names your journey. A plan, never your location.',
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
        ),
        section(
          'Type',
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final k in PlanKind.values)
                Semantics(
                  selected: k == _kind,
                  inMutuallyExclusiveGroup: true,
                  child: k == _kind
                      ? NomadButton(label: k.label, compact: true, onPressed: () => setState(() => _kind = k))
                      : NomadButton.secondary(
                          label: k.label,
                          compact: true,
                          onPressed: () => setState(() => _kind = k),
                        ),
                ),
            ],
          ),
        ),
        section(
          'When',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MergeSemantics(
                child: Row(
                  children: [
                    const Expanded(child: NomadText('No date yet', spec: NomadTypeTokens.titleM)),
                    Switch(
                      value: _noDate,
                      activeTrackColor: c.accentMeadow,
                      onChanged: (v) => setState(() => _noDate = v),
                    ),
                  ],
                ),
              ),
              if (_noDate)
                NomadText(
                  'It waits beside the line until you give it a day.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkTertiary,
                )
              else ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    NomadButton.secondary(
                      label: JourneyFormat.day(_day),
                      icon: NomadGlyphs.bookings,
                      compact: true,
                      onPressed: () => unawaited(_pickDay()),
                    ),
                    NomadButton.secondary(
                      label: _start == null ? 'Add a start time' : 'Starts ${_fmt(_start!)}',
                      icon: NomadGlyphs.clock,
                      compact: true,
                      onPressed: () => unawaited(_pickStart()),
                    ),
                    if (_start != null)
                      NomadButton.secondary(
                        label: _end == null ? 'Add an end time' : 'Ends ${_fmt(_end!)}',
                        compact: true,
                        onPressed: () => unawaited(_pickEnd()),
                      ),
                    if (_start != null)
                      NomadButton.ghost(
                        label: 'All day',
                        compact: true,
                        onPressed: () => setState(() => _start = _end = null),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                NomadText(
                  _start == null
                      ? 'All day on ${JourneyFormat.day(_day)}.'
                      : overnight
                      ? 'Ends the next day.'
                      : 'On ${JourneyFormat.day(_day)}.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkTertiary,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        NomadTextField(
          label: 'Note',
          controller: _note,
          hint: 'Table for 2 · ref RM-2231',
          helper: 'Optional. Shown under the title.',
          textInputAction: TextInputAction.done,
        ),
        const SizedBox(height: 24),
        NomadButton(label: editing ? 'Save changes' : 'Add to my line', expand: true, onPressed: _save),
        if (editing) ...[
          const SizedBox(height: 8),
          NomadButton(
            label: 'Delete stop',
            variant: NomadButtonVariant.destructive,
            expand: true,
            onPressed: () => unawaited(_delete()),
          ),
        ],
      ],
    );
  }
}
