import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../data/care_models.dart';
import '../data/care_store.dart';
import '../iroh/iroh_interview.dart';
import 'care_widgets.dart';

/// Blood type, allergies (with how severe), conditions and a note for a
/// responder. Each change is saved as it's made.
class MedicalCardScreen extends StatefulWidget {
  const MedicalCardScreen({super.key, required this.store, required this.userId});

  final CareStore store;
  final String userId;

  @override
  State<MedicalCardScreen> createState() => _MedicalCardScreenState();
}

class _MedicalCardScreenState extends State<MedicalCardScreen> {
  late final _notes = TextEditingController(text: widget.store.recordFor(widget.userId).basics.notes);
  final _allergy = TextEditingController();
  final _condition = TextEditingController();
  Severity _severity = Severity.moderate;

  /// Just removed: shown in its place with Undo for a few seconds.
  HealthItem? _removed;
  Timer? _forget;

  @override
  void dispose() {
    _forget?.cancel();
    _saveNotes();
    _notes.dispose();
    _allergy.dispose();
    _condition.dispose();
    super.dispose();
  }

  CareRecord get _record => widget.store.recordFor(widget.userId);

  void _saveNotes() {
    final b = _record.basics;
    final typed = _notes.text.trim().isEmpty ? null : _notes.text.trim();
    if (typed != b.notes) unawaited(widget.store.saveBasics(widget.userId, bloodType: b.bloodType, notes: typed));
  }

  Future<void> _add(HealthItemKind kind) async {
    final field = kind == HealthItemKind.allergy ? _allergy : _condition;
    final name = field.text.trim();
    if (name.isEmpty) return;
    await widget.store.saveItem(
      HealthItem(
        id: widget.store.newId(),
        userId: widget.userId,
        kind: kind,
        name: name[0].toUpperCase() + name.substring(1),
        severity: kind == HealthItemKind.allergy ? _severity : null,
        createdAt: DateTime.now(),
      ),
    );
    field.clear();
  }

  Future<void> _remove(HealthItem item) async {
    await widget.store.deleteItem(item.id);
    if (!mounted) return;
    setState(() => _removed = item);
    _forget?.cancel();
    _forget = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _removed = null);
    });
  }

  Future<void> _undo() async {
    final item = _removed;
    if (item == null) return;
    _forget?.cancel();
    setState(() => _removed = null);
    await widget.store.saveItem(item);
  }

  /// "Penicillin removed · Undo", where it was.
  Widget _undoRow(HealthItemKind kind) {
    final gone = _removed;
    if (gone == null || gone.kind != kind) return const SizedBox.shrink();
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: NomadText(
                '${gone.name} removed',
                spec: NomadTypeTokens.bodyM,
                color: context.nomadColors.inkTertiary,
              ),
            ),
          ),
          NomadButton.ghost(label: 'Undo', compact: true, onPressed: () => unawaited(_undo())),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    // Dense list: the Kit tag tucks into the bar instead of covering rows.
    return DockKit(
      child: Material(
        color: c.surfaceGround,
        child: ListenableBuilder(
          listenable: widget.store,
          builder: (context, _) {
            final r = _record;
            return CustomScrollView(
              slivers: [
                NomadSliverAppBar(
                  kicker: 'Care · shown to a responder',
                  title: 'Medical card',
                  backLabel: 'Care',
                  onBack: () => Navigator.of(context).maybePop(),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(m, 4, m, 40 + MediaQuery.paddingOf(context).bottom),
                  sliver: SliverList.list(
                    children: [
                      NomadText(
                        'Saved as you go, on this phone only. The SOS screen shows it in large type for whoever is helping you.',
                        spec: NomadTypeTokens.bodyS,
                        color: c.inkSecondary,
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: NomadButton.ghost(
                          label: 'Or answer a few questions with Iroh',
                          icon: NomadGlyphs.message,
                          compact: true,
                          onPressed: () =>
                              unawaited(IrohInterview.open(context, store: widget.store, userId: widget.userId)),
                        ),
                      ),
                      NomadSection(
                        title: 'Blood type',
                        children: [
                          const SizedBox(height: 4),
                          NomadChoiceRow<String?>(
                            value: r.basics.bloodType,
                            options: [for (final t in bloodTypes) (t, t), (null, 'Not sure')],
                            onChanged: (t) =>
                                unawaited(widget.store.saveBasics(widget.userId, bloodType: t, notes: r.basics.notes)),
                          ),
                        ],
                      ),
                      NomadSection(
                        title: 'Allergies',
                        children: [
                          if (r.allergies.isEmpty && _removed?.kind != HealthItemKind.allergy)
                            const _None('No allergies listed.')
                          else
                            for (final a in r.allergies)
                              _ItemRow(
                                title: a.name,
                                tag: a.severity?.label,
                                severe: a.severity == Severity.severe,
                                onRemove: () => unawaited(_remove(a)),
                              ),
                          _undoRow(HealthItemKind.allergy),
                          const SizedBox(height: 12),
                          NomadTextField(
                            label: 'Add an allergy',
                            controller: _allergy,
                            hint: 'Penicillin, peanuts, bee stings…',
                            textCapitalization: TextCapitalization.sentences,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => unawaited(_add(HealthItemKind.allergy)),
                          ),
                          const SizedBox(height: 10),
                          NomadText('How bad is the reaction?', spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                          const SizedBox(height: 6),
                          NomadChoiceRow<Severity>(
                            value: _severity,
                            options: [for (final s in Severity.values) (s, s.label)],
                            onChanged: (s) => setState(() => _severity = s),
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: NomadButton.secondary(
                              label: 'Add allergy',
                              compact: true,
                              onPressed: () => unawaited(_add(HealthItemKind.allergy)),
                            ),
                          ),
                        ],
                      ),
                      NomadSection(
                        title: 'Conditions',
                        children: [
                          if (r.conditions.isEmpty && _removed?.kind != HealthItemKind.condition)
                            const _None('No conditions listed.')
                          else
                            for (final x in r.conditions)
                              _ItemRow(title: x.name, onRemove: () => unawaited(_remove(x))),
                          _undoRow(HealthItemKind.condition),
                          const SizedBox(height: 12),
                          NomadTextField(
                            label: 'Add a condition',
                            controller: _condition,
                            hint: 'Asthma, diabetes, epilepsy…',
                            textCapitalization: TextCapitalization.sentences,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => unawaited(_add(HealthItemKind.condition)),
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: NomadButton.secondary(
                              label: 'Add condition',
                              compact: true,
                              onPressed: () => unawaited(_add(HealthItemKind.condition)),
                            ),
                          ),
                        ],
                      ),
                      NomadSection(
                        title: 'For a responder',
                        children: [
                          const SizedBox(height: 4),
                          NomadTextField(
                            label: 'Note',
                            controller: _notes,
                            hint: 'Inhaler in my left pocket',
                            helper: 'Anything someone helping you should know. Saved when you leave.',
                            textCapitalization: TextCapitalization.sentences,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _saveNotes(),
                          ),
                        ],
                      ),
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

class _None extends StatelessWidget {
  const _None(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: NomadText(text, spec: NomadTypeTokens.bodyM, color: context.nomadColors.inkTertiary),
  );
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.title, required this.onRemove, this.tag, this.severe = false});

  final String title;
  final String? tag;
  final bool severe;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Expanded(child: NomadText(title, spec: NomadTypeTokens.titleM)),
          if (tag != null) NomadPill(tag!, warning: severe),
          IconAction(glyph: NomadGlyphs.close, label: 'Remove $title', onPressed: onRemove),
        ],
      ),
    );
  }
}
