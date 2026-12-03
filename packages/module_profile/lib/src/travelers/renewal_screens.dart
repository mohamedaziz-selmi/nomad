part of 'travelers_screens.dart';

/// Opens the renewal of [documentId], starting it if there is none yet.
Future<void> _openRenewal(
  BuildContext context,
  TravelersStore store,
  LocalAccounts accounts,
  String ownerId,
  String documentId,
) async {
  try {
    await store.startRenewal(ownerId, documentId);
  } catch (e) {
    if (context.mounted) _say(context, e);
    return;
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => RenewalScreen(store: store, accounts: accounts, ownerId: ownerId, documentId: documentId),
    ),
  );
}

/// From the expiring-documents banner: straight to the renewal when one
/// document needs it, otherwise a list to choose from.
Future<void> _chooseRenewal(
  BuildContext context,
  TravelersStore store,
  LocalAccounts accounts,
  String ownerId,
  List<TravelDocument> documents,
  Map<String, String> names,
) async {
  if (documents.isEmpty) return;
  var chosen = documents.length == 1 ? documents.single : null;
  if (chosen == null) {
    final today = DateTime.now();
    chosen = await showModalBottomSheet<TravelDocument>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => _Sheet(
        title: 'Renew which document?',
        children: [
          for (final d in documents)
            ListTile(
              contentPadding: EdgeInsets.zero,
              minVerticalPadding: 12,
              leading: Icon(documentTypeIcon(d.type)),
              title: Text(d.displayName),
              subtitle: Text([?names['${d.holder.name}:${d.holderId}'], _countdown(d, today)].join(' · ')),
              onTap: () => Navigator.pop(sheet, d),
            ),
        ],
      ),
    );
  }
  if (chosen == null || !context.mounted) return;
  await _openRenewal(context, store, accounts, ownerId, chosen.id);
}

class _RenewalData {
  const _RenewalData(this.document, this.task, this.travelers, this.companions, this.replacement);
  final TravelDocument? document;
  final RenewalTask? task;
  final List<Traveler> travelers;
  final List<Companion> companions;
  final TravelDocument? replacement;
}

/// The renewal of one document as four steps, top to bottom. The person
/// records what they did; NOMAD keeps the dates and reminds them.
class RenewalScreen extends StatefulWidget {
  const RenewalScreen({
    super.key,
    required this.store,
    required this.accounts,
    required this.ownerId,
    required this.documentId,
  });
  final TravelersStore store;
  final LocalAccounts accounts;
  final String ownerId;
  final String documentId;
  @override
  State<RenewalScreen> createState() => _RenewalScreenState();
}

class _RenewalScreenState extends State<RenewalScreen> {
  late Future<_RenewalData> _data = _fetch();
  final notes = TextEditingController();
  bool _notesLoaded = false;
  bool busy = false;

  Future<_RenewalData> _fetch() async {
    final doc = await widget.store.document(widget.ownerId, widget.documentId);
    final task = doc == null ? null : await widget.store.renewalTask(widget.ownerId, doc.id);
    final replacementId = task?.replacementId;
    return _RenewalData(
      doc,
      task,
      await widget.store.travelers(widget.ownerId),
      await widget.store.companions(widget.ownerId),
      replacementId == null ? null : await widget.store.document(widget.ownerId, replacementId),
    );
  }

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_reload);
  }

  @override
  void dispose() {
    widget.store.removeListener(_reload);
    notes.dispose();
    super.dispose();
  }

  void _reload() {
    if (mounted) {
      setState(() {
        _data = _fetch();
      });
    }
  }

  /// Saves a change to the task; buttons are off while it runs.
  Future<bool> _save(RenewalTask next, [String? done]) async {
    if (busy) return false;
    setState(() => busy = true);
    try {
      await widget.store.saveRenewalTask(next);
      if (done != null && mounted) _say(context, done);
      return true;
    } catch (e) {
      if (mounted) _say(context, e);
      return false;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _pickDate(RenewalTask task) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      helpText: 'Appointment date',
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 5),
      initialDate: task.appointmentOn ?? now,
    );
    if (picked != null) await _save(task.copyWith(appointmentOn: picked));
  }

  Future<void> _pickTime(RenewalTask task) async {
    final m = task.appointmentMinutes;
    final picked = await showTimePicker(
      context: context,
      helpText: 'Appointment time (optional)',
      initialTime: m == null ? const TimeOfDay(hour: 9, minute: 0) : TimeOfDay(hour: m ~/ 60, minute: m % 60),
    );
    if (picked != null) await _save(task.copyWith(appointmentMinutes: picked.hour * 60 + picked.minute));
  }

  /// "New document received": the document form, prefilled with the same
  /// holder and type and linked to the old one; then the offer to archive it.
  Future<void> _received(_RenewalData data, TravelDocument old, RenewalTask task) async {
    final made = await showModalBottomSheet<TravelDocument>(
      context: context,
      isScrollControlled: true,
      builder: (_) => DocumentForm(
        ownerId: widget.ownerId,
        travelers: data.travelers,
        companions: data.companions,
        renews: old,
        mrzScanner: documentMrzScanner,
      ),
    );
    if (made == null || !mounted) return;
    final saved = await _saveDocumentFromForm(context, widget.store, made);
    if (saved == null || !mounted) return;
    final today = DateTime.now();
    if (!await _save(
      task.copyWith(receivedOn: DateTime(today.year, today.month, today.day), replacementId: saved.id),
    )) {
      return;
    }
    if (!mounted) return;
    final archive = await _confirm(
      context,
      'Archive the old ${old.type.label.toLowerCase()}?',
      'It stays in your wallet under “Archived”, with its pages, and stops counting for alerts and checks. '
          'You can take it back out at any time.',
      'Archive',
    );
    if (!archive) return;
    try {
      await widget.store.setArchived(widget.ownerId, old.id, archived: true);
      if (mounted) _say(context, 'The old document is archived.');
    } catch (e) {
      if (mounted) _say(context, e);
    }
  }

  void _openDocument(String id) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          DocumentScreen(store: widget.store, accounts: widget.accounts, ownerId: widget.ownerId, documentId: id),
    ),
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<_RenewalData>(
    future: _data,
    builder: (context, snap) {
      final c = context.nomadColors;
      final data = snap.data;
      if (snap.hasError) {
        return _page(
          context,
          kicker: 'Renewal',
          title: 'Renewal',
          children: [
            NomadErrorCard(message: 'This renewal could not be loaded.', actionLabel: 'Retry', onAction: _reload),
          ],
        );
      }
      if (data == null) {
        return _page(context, kicker: 'Renewal', title: '…', children: const [NomadSkeleton(lines: 4)]);
      }
      final doc = data.document;
      final task = data.task;
      if (doc == null || task == null) {
        return _page(
          context,
          kicker: 'Renewal',
          title: 'Not found',
          children: [NomadNotice(doc == null ? 'This document was deleted.' : 'This renewal was removed.')],
        );
      }
      if (!_notesLoaded) {
        notes.text = task.notes;
        _notesLoaded = true;
      }
      final today = DateTime.now();
      final holder = doc.holder == DocumentHolder.companion
          ? data.companions.where((p) => p.id == doc.holderId).firstOrNull?.fullName
          : data.travelers.where((t) => t.id == doc.holderId).firstOrNull?.fullName;
      final appointment = task.appointmentOn;
      return _page(
        context,
        kicker: ['Renewal', ?holder].join(' · '),
        title: doc.displayName,
        children: [
          if (doc.archived) ...[
            const NomadNotice('This document is archived. Its renewal is kept here for reference.'),
            const SizedBox(height: 12),
          ],
          _RenewalStepTile(
            index: 1,
            step: RenewalStep.expiryDetected,
            done: true,
            children: [
              NomadText(
                doc.expiresOn == null
                    ? 'This document has no expiry date on file.'
                    : 'Expires ${_day(doc.expiresOn!)} · ${_countdown(doc, today)}.',
                spec: NomadTypeTokens.bodyM,
              ),
              NomadText('Automatic, from the expiry date.', spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
            ],
          ),
          _RenewalStepTile(
            index: 2,
            step: RenewalStep.appointmentBooked,
            done: task.done(RenewalStep.appointmentBooked),
            children: [
              NomadText(
                appointment == null
                    ? 'No appointment yet.'
                    : 'On ${_day(appointment)}${task.appointmentTime == null ? '' : ' at ${task.appointmentTime}'}.',
                spec: NomadTypeTokens.bodyM,
              ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  NomadButton.secondary(
                    label: appointment == null ? 'Set the date' : 'Change the date',
                    compact: true,
                    onPressed: busy ? null : () => _pickDate(task),
                  ),
                  if (appointment != null) ...[
                    NomadButton.secondary(
                      label: task.appointmentMinutes == null ? 'Add a time' : 'Change the time',
                      compact: true,
                      onPressed: busy ? null : () => _pickTime(task),
                    ),
                    NomadButton.ghost(
                      label: 'Clear',
                      compact: true,
                      semanticLabel: 'Clear the appointment',
                      onPressed: busy ? null : () => _save(task.copyWith(clearAppointment: true)),
                    ),
                  ],
                ],
              ),
            ],
          ),
          _RenewalStepTile(
            index: 3,
            step: RenewalStep.applicationSubmitted,
            done: task.done(RenewalStep.applicationSubmitted),
            children: [
              NomadText(
                task.submittedOn == null ? 'Not submitted yet.' : 'Submitted on ${_day(task.submittedOn!)}.',
                spec: NomadTypeTokens.bodyM,
              ),
              if (task.submittedOn == null)
                NomadButton.secondary(
                  label: 'Mark as submitted',
                  compact: true,
                  onPressed: busy
                      ? null
                      : () => _save(task.copyWith(submittedOn: DateTime(today.year, today.month, today.day))),
                )
              else if (!task.finished)
                NomadButton.ghost(
                  label: 'Undo',
                  compact: true,
                  semanticLabel: 'Undo: application not submitted',
                  onPressed: busy ? null : () => _save(task.copyWith(clearSubmitted: true)),
                ),
            ],
          ),
          _RenewalStepTile(
            index: 4,
            step: RenewalStep.documentReceived,
            done: task.finished,
            last: true,
            children: [
              NomadText(
                task.receivedOn == null ? 'Not received yet.' : 'Received on ${_day(task.receivedOn!)}.',
                spec: NomadTypeTokens.bodyM,
              ),
              if (!task.finished)
                NomadButton(
                  label: 'New document received',
                  compact: true,
                  onPressed: busy ? null : () => _received(data, doc, task),
                )
              else ...[
                if (data.replacement case final r?)
                  NomadLinkRow(title: 'New document', value: r.displayName, onTap: () => _openDocument(r.id)),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (!doc.archived)
                      NomadButton.secondary(
                        label: 'Archive the old document',
                        compact: true,
                        onPressed: busy
                            ? null
                            : () async {
                                try {
                                  await widget.store.setArchived(widget.ownerId, doc.id, archived: true);
                                } catch (e) {
                                  if (context.mounted) _say(context, e);
                                }
                              },
                      ),
                    NomadButton.ghost(
                      label: 'Undo',
                      compact: true,
                      semanticLabel: 'Undo: new document not received',
                      onPressed: busy ? null : () => _save(task.copyWith(clearReceived: true)),
                    ),
                  ],
                ),
              ],
            ],
          ),
          NomadSection(
            title: 'Notes',
            children: [
              NomadTextField(
                label: 'Notes (optional)',
                hint: 'e.g. what to bring, the office address, the fee',
                controller: notes,
                minLines: 2,
                maxLines: 5,
              ),
              const SizedBox(height: 8),
              NomadButton.secondary(
                label: 'Save notes',
                compact: true,
                onPressed: busy ? null : () => _save(task.copyWith(notes: notes.text), 'Notes saved.'),
              ),
            ],
          ),
          NomadSection(
            title: 'Reminders',
            children: [
              NomadText(
                task.finished
                    ? 'This renewal is done: no more reminders.'
                    : appointment != null
                    ? 'At 09:00 the day before and on the morning of the appointment.'
                    : doc.expiresOn == null
                    ? 'Set an appointment date to be reminded the day before and on the morning.'
                    : 'While no appointment is set: a “Book your appointment” reminder '
                          '${TravelersStore.bookingNudgeDays} days before expiry, at 09:00.',
                spec: NomadTypeTokens.bodyS,
                color: c.inkSecondary,
              ),
              NomadText(
                'Reminders ring on this phone only and never show the document number.',
                spec: NomadTypeTokens.bodyS,
                color: c.inkTertiary,
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              NomadButton.secondary(label: 'Open the document', compact: true, onPressed: () => _openDocument(doc.id)),
              NomadButton(
                label: 'Remove this renewal',
                variant: NomadButtonVariant.destructive,
                compact: true,
                onPressed: busy
                    ? null
                    : () async {
                        if (!await _confirm(
                          context,
                          'Remove this renewal?',
                          'Its dates, notes and reminders are removed. The document itself stays.',
                          'Remove',
                        )) {
                          return;
                        }
                        try {
                          await widget.store.deleteRenewalTask(widget.ownerId, doc.id);
                          if (context.mounted) Navigator.of(context).maybePop();
                        } catch (e) {
                          if (context.mounted) _say(context, e);
                        }
                      },
              ),
            ],
          ),
        ],
      );
    },
  );
}

/// One step of the vertical stepper: a numbered marker (a tick once done),
/// the line down to the next step, and the step's content beside it.
class _RenewalStepTile extends StatelessWidget {
  const _RenewalStepTile({
    required this.index,
    required this.step,
    required this.done,
    required this.children,
    this.last = false,
  });
  final int index;
  final RenewalStep step;
  final bool done;
  final bool last;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: done ? c.accentMeadow : c.surfaceSunken,
                  border: Border.all(color: done ? c.accentMeadow : c.lineHairline),
                ),
                child: done
                    ? Icon(Icons.check, size: 18, color: c.surfaceGround)
                    : ExcludeSemantics(
                        child: NomadText('$index', spec: NomadTypeTokens.labelMicro, color: c.inkSecondary),
                      ),
              ),
              if (!last) Expanded(child: Container(width: 2, color: done ? c.accentMeadow : c.lineHairline)),
            ],
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: last ? 0 : 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    label: 'Step $index of ${RenewalStep.values.length}: ${step.label}, ${done ? 'done' : 'to do'}',
                    excludeSemantics: true,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 3, bottom: 4),
                      child: NomadText(step.label, spec: NomadTypeTokens.titleM),
                    ),
                  ),
                  ...children,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
