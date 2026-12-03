import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../data/appointments.dart';
import '../data/care_store.dart';

/// Adds or edits a medical appointment.
Future<void> showAppointmentSheet(
  BuildContext context, {
  required CareStore store,
  required String userId,
  Appointment? existing,
  DateTime Function() clock = DateTime.now,
}) => showNomadSheet<void>(
  context: context,
  expand: true,
  builder: (_) => AppointmentSheet(store: store, userId: userId, existing: existing, clock: clock),
);

class AppointmentSheet extends StatefulWidget {
  const AppointmentSheet({
    super.key,
    required this.store,
    required this.userId,
    this.existing,
    this.clock = DateTime.now,
  });

  final CareStore store;
  final String userId;
  final Appointment? existing;
  final DateTime Function() clock;

  @override
  State<AppointmentSheet> createState() => _AppointmentSheetState();
}

class _AppointmentSheetState extends State<AppointmentSheet> {
  late final _title = TextEditingController(text: widget.existing?.title);
  late final _doctor = TextEditingController(text: widget.existing?.doctor);
  late final _place = TextEditingController(text: widget.existing?.place);
  late final _notes = TextEditingController(text: widget.existing?.notes);
  late bool _remind = widget.existing?.remind ?? true;
  late DateTime _at = widget.existing?.at ?? _tomorrowMorning();
  final _form = GlobalKey<FormState>();
  AutovalidateMode _check = AutovalidateMode.disabled;
  bool _busy = false;

  DateTime _tomorrowMorning() {
    final t = widget.clock().add(const Duration(days: 1));
    return DateTime(t.year, t.month, t.day, 9);
  }

  @override
  void dispose() {
    for (final c in [_title, _doctor, _place, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _clean(String s) => s.trim().isEmpty ? null : s.trim();

  Future<void> _pickDay() async {
    final today = DateUtils.dateOnly(widget.clock());
    final d = await showNomadDateRangeSheet(
      context: context,
      today: today,
      title: 'Which day?',
      start: DateUtils.dateOnly(_at),
      range: false,
      firstDate: today.subtract(const Duration(days: 365)),
      lastDate: today.add(const Duration(days: 365 * 3)),
    );
    if (d == null || !mounted) return;
    setState(() => _at = DateTime(d.start.year, d.start.month, d.start.day, _at.hour, _at.minute));
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_at),
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (t == null || !mounted) return;
    setState(() => _at = DateTime(_at.year, _at.month, _at.day, t.hour, t.minute));
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) {
      setState(() => _check = AutovalidateMode.onUserInteraction);
      return;
    }
    setState(() => _busy = true);
    final e = widget.existing;
    await widget.store.saveAppointment(
      Appointment(
        id: e?.id ?? widget.store.newId(),
        userId: widget.userId,
        title: _title.text.trim(),
        at: _at,
        doctor: _clean(_doctor.text),
        place: _clean(_place.text),
        notes: _clean(_notes.text),
        remind: _remind,
        createdAt: e?.createdAt ?? widget.clock(),
      ),
    );
    NomadHaptics.done();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    var confirmed = false;
    await showNomadDialog<void>(
      context: context,
      title: 'Delete ${widget.existing!.title}?',
      body: 'The appointment and its reminders are removed from this phone.',
      primaryLabel: 'Delete',
      secondaryLabel: 'Keep',
      onPrimary: () => confirmed = true,
    );
    if (!confirmed) return;
    await widget.store.deleteAppointment(widget.existing!.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    final now = widget.clock();
    final past = _at.isBefore(now);
    final when = appointmentWhen(_at, now);
    final cut = when.lastIndexOf(' ');
    return Form(
      key: _form,
      autovalidateMode: _check,
      child: ListView(
        padding: EdgeInsets.fromLTRB(m, 8, m, 32),
        children: [
          Semantics(
            header: true,
            child: NomadText(
              widget.existing == null ? 'Add an appointment' : 'Edit appointment',
              spec: NomadTypeTokens.displayS,
            ),
          ),
          const SizedBox(height: 4),
          NomadText(
            'A doctor, a dentist, a vaccination, a check-up. Kept with your medical card.',
            spec: NomadTypeTokens.bodyS,
            color: c.inkSecondary,
          ),
          const SizedBox(height: 20),
          NomadTextField(
            label: 'What for',
            controller: _title,
            hint: 'Dentist',
            textCapitalization: TextCapitalization.sentences,
            validator: (v) => (v ?? '').trim().isEmpty ? 'Say what the appointment is for.' : null,
          ),
          const SizedBox(height: 16),
          const NomadText('When', spec: NomadTypeTokens.titleM),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              NomadButton.secondary(label: when.substring(0, cut), compact: true, onPressed: _pickDay),
              NomadButton.secondary(label: when.substring(cut + 1), compact: true, onPressed: _pickTime),
            ],
          ),
          if (past) ...[
            const SizedBox(height: 8),
            NomadText(
              'This time has passed: it is kept as a past appointment.',
              spec: NomadTypeTokens.bodyS,
              color: c.inkSecondary,
            ),
          ],
          const SizedBox(height: 16),
          NomadTextField(
            label: 'Who with',
            controller: _doctor,
            hint: 'Dr Ben Salah',
            helper: 'Optional.',
            textCapitalization: TextCapitalization.words,
          ),
          const SizedBox(height: 16),
          NomadTextField(
            label: 'Where',
            controller: _place,
            hint: 'Clinique El Manar, 2nd floor',
            helper: 'Optional.',
            textCapitalization: TextCapitalization.sentences,
          ),
          const SizedBox(height: 16),
          NomadTextField(
            label: 'To bring or to ask',
            controller: _notes,
            hint: 'Fasting. Bring the last results.',
            helper: 'Optional.',
            minLines: 1,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const NomadText('Remind me', spec: NomadTypeTokens.titleM),
                    NomadText(
                      'A notification the day before and an hour before.',
                      spec: NomadTypeTokens.bodyS,
                      color: c.inkSecondary,
                    ),
                  ],
                ),
              ),
              Switch(value: _remind && !past, onChanged: past ? null : (v) => setState(() => _remind = v)),
            ],
          ),
          const SizedBox(height: 20),
          NomadButton(label: 'Save', expand: true, loading: _busy, onPressed: () => unawaited(_save())),
          if (widget.existing != null) ...[
            const SizedBox(height: 4),
            NomadButton.ghost(label: 'Delete appointment', expand: true, onPressed: () => unawaited(_delete())),
          ],
        ],
      ),
    );
  }
}

/// What a row says under the title: "Tomorrow 09:00 · Dr Ben Salah · Clinique El Manar".
String appointmentLine(Appointment a, DateTime now) => [appointmentWhen(a.at, now), ?a.doctor, ?a.place].join(' · ');

/// Every appointment: the ones to come, then the past ones.
class AppointmentsScreen extends StatelessWidget {
  const AppointmentsScreen({super.key, required this.store, required this.userId, this.clock = DateTime.now});

  final CareStore store;
  final String userId;
  final DateTime Function() clock;

  @override
  Widget build(BuildContext context) {
    final m = NomadLayout.of(context).screenMargin;
    return Scaffold(
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final now = clock();
          final all = store.appointmentsFor(userId);
          final coming = all.where((a) => !a.isPast(now)).toList();
          final past = all.where((a) => a.isPast(now)).toList().reversed.toList();
          void open([Appointment? a]) =>
              unawaited(showAppointmentSheet(context, store: store, userId: userId, existing: a, clock: clock));
          return CustomScrollView(
            slivers: [
              NomadSliverAppBar(kicker: 'Care', title: 'Appointments', onBack: () => Navigator.of(context).maybePop()),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(m, 8, m, 32),
                sliver: SliverList.list(
                  children: [
                    NomadSection(
                      title: 'To come',
                      children: [
                        if (coming.isEmpty)
                          NomadText(
                            'Nothing planned.',
                            spec: NomadTypeTokens.bodyS,
                            color: context.nomadColors.inkSecondary,
                          ),
                        for (final a in coming)
                          NomadLinkRow(title: a.title, value: appointmentLine(a, now), onTap: () => open(a)),
                        const SizedBox(height: 8),
                        NomadButton.secondary(label: 'Add an appointment', onPressed: open),
                      ],
                    ),
                    if (past.isNotEmpty)
                      NomadSection(
                        title: 'Past',
                        children: [
                          for (final a in past)
                            NomadLinkRow(title: a.title, value: appointmentLine(a, now), onTap: () => open(a)),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
