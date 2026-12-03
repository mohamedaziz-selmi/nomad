import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../care_emergency.dart';
import '../data/care_models.dart';
import '../data/care_store.dart';
import 'care_motion.dart';
import 'care_widgets.dart';

/// Write or edit a care plan: what it's for, when to use it, the steps in
/// order. A plan only reaches the SOS screen once it's been reviewed; any
/// change afterwards needs a fresh review (handoff §3.4: never show a plan
/// nobody has checked).
class PlanScreen extends StatefulWidget {
  const PlanScreen({super.key, required this.store, required this.userId, this.planId});

  final CareStore store;
  final String userId;

  /// Null = a new plan.
  final String? planId;

  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends State<PlanScreen> {
  late final CarePlan? _saved = widget.planId == null
      ? null
      : widget.store.recordFor(widget.userId).plans.where((p) => p.id == widget.planId).firstOrNull;
  late final String _id = _saved?.id ?? widget.store.newId();
  late final _title = TextEditingController(text: _saved?.title);
  late final _situation = TextEditingController(text: _saved?.situation);
  final _step = TextEditingController();
  late final List<String> _steps = [...?_saved?.steps];

  /// A person's first plan is the one the SOS screen offers.
  late bool _forEmergency = _saved?.forEmergency ?? widget.store.recordFor(widget.userId).plans.isEmpty;
  String? _titleErr, _stepsErr, _notice;
  bool _busy = false;
  final _titleKey = GlobalKey();
  final _stepKey = GlobalKey();

  @override
  void dispose() {
    _title.dispose();
    _situation.dispose();
    _step.dispose();
    super.dispose();
  }

  CarePlan? get _current => widget.store.recordFor(widget.userId).plans.where((p) => p.id == _id).firstOrNull;

  /// True when what's on screen differs from what was saved.
  bool _differs(CarePlan? saved) =>
      saved == null ||
      saved.title != _title.text.trim() ||
      (saved.situation ?? '') != _situation.text.trim() ||
      saved.steps.length != _steps.length ||
      [for (var i = 0; i < _steps.length; i++) saved.steps[i] != _steps[i]].any((x) => x);

  void _addStep() {
    final s = _step.text.trim();
    if (s.isEmpty) return;
    setState(() {
      _steps.add(s);
      _stepsErr = null;
    });
    _step.clear();
  }

  /// A step was dragged from [from] and dropped at [to] (its place once lifted out).
  void _reorder(int from, int to) => setState(() {
    final s = _steps.removeAt(from);
    _steps.insert(to, s);
    NomadHaptics.done();
  });

  bool _validate() {
    setState(() {
      _titleErr = _title.text.trim().isEmpty ? 'Name the plan, e.g. "Asthma attack".' : null;
      _stepsErr = _steps.isEmpty ? 'Add at least one step.' : null;
    });
    final firstError = _titleErr != null ? _titleKey : (_stepsErr != null ? _stepKey : null);
    // The Save button is at the bottom: bring the first problem into view.
    if (firstError?.currentContext case final ctx?) unawaited(Scrollable.ensureVisible(ctx, alignment: 0.2));
    return firstError == null;
  }

  /// Saves the draft. Changed content loses its review.
  Future<CarePlan?> _save({bool reviewed = false}) async {
    if (_step.text.trim().isNotEmpty) _addStep();
    if (!_validate()) return null;
    setState(() => _busy = true);
    final before = _current;
    final changed = _differs(before);
    final now = DateTime.now();
    final plan = CarePlan(
      id: _id,
      userId: widget.userId,
      title: _title.text.trim(),
      situation: _situation.text.trim().isEmpty ? null : _situation.text.trim(),
      steps: List.unmodifiable(_steps),
      reviewedAt: reviewed ? now : (changed ? null : before?.reviewedAt),
      forEmergency: _forEmergency,
      updatedAt: changed || before == null ? now : before.updatedAt,
    );
    await widget.store.savePlan(plan);
    if (!mounted) return plan;
    setState(() {
      _busy = false;
      // The store may have set it (the only plan is always the one offered).
      _forEmergency = _current?.forEmergency ?? _forEmergency;
      _notice = reviewed
          ? 'Reviewed. ${_forEmergency ? 'The SOS screen offers it now.' : 'Turn on "Show on the SOS screen" to offer it there.'}'
          : changed && before?.reviewed == true
          ? 'Saved. It changed since its review, so it is off the SOS screen until you review it again.'
          : 'Saved.';
    });
    return plan;
  }

  /// "Save plan": saved, said so, and back to where they came from.
  Future<void> _saveAndLeave() async {
    final plan = await _save();
    if (plan == null || !mounted) return;
    NomadHaptics.allDone();
    showCareToast(
      context,
      plan.reviewed
          ? 'Plan saved'
          : _forEmergency
          ? 'Plan saved. Review it to put it on the SOS screen'
          : 'Plan saved. Not reviewed yet',
    );
    await Navigator.of(context).maybePop();
  }

  void _read() {
    unawaited(
      Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => PlanReader(
            title: _title.text.trim(),
            situation: _situation.text.trim().isEmpty ? null : _situation.text.trim(),
            steps: _steps,
          ),
        ),
      ),
    );
  }

  Future<void> _delete() async {
    var confirmed = false;
    await showNomadDialog<void>(
      context: context,
      title: 'Delete this plan?',
      body: 'It is removed from this phone and from the SOS screen.',
      primaryLabel: 'Delete',
      secondaryLabel: 'Keep',
      onPrimary: () => confirmed = true,
    );
    if (!confirmed) return;
    await widget.store.deletePlan(_id);
    if (mounted) await Navigator.of(context).maybePop();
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
          listenable: Listenable.merge([widget.store, _title, _situation]),
          builder: (context, _) {
            final saved = _current;
            final dirty = _differs(saved);
            final reviewedAt = saved?.reviewedAt;
            return CustomScrollView(
              slivers: [
                NomadSliverAppBar(
                  kicker: 'Care · care plan',
                  title: saved == null ? 'New plan' : saved.title,
                  backLabel: 'Care',
                  onBack: () => Navigator.of(context).maybePop(),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(m, 4, m, 40 + MediaQuery.paddingOf(context).bottom),
                  sliver: SliverList.list(
                    children: [
                      NomadTextField(
                        key: _titleKey,
                        label: 'Plan for',
                        controller: _title,
                        error: _titleErr,
                        hint: 'Asthma attack',
                        textCapitalization: TextCapitalization.sentences,
                        textInputAction: TextInputAction.next,
                      ),
                      const SizedBox(height: 16),
                      NomadTextField(
                        label: 'When to use it',
                        controller: _situation,
                        hint: "Wheezing, tight chest, can't finish a sentence",
                        helper: 'Optional. Helps someone recognise the moment.',
                        textCapitalization: TextCapitalization.sentences,
                        textInputAction: TextInputAction.next,
                      ),
                      NomadSection(
                        title: 'Steps, in order',
                        children: [
                          if (_steps.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: NomadText(
                                'No steps yet. Keep each one short enough to read in a hurry.',
                                spec: NomadTypeTokens.bodyM,
                                color: c.inkTertiary,
                              ),
                            ),
                          if (_steps.length > 1)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: NomadText(
                                'Hold the handle and drag a step to change the order.',
                                spec: NomadTypeTokens.bodyS,
                                color: c.inkTertiary,
                              ),
                            ),
                          ReorderableListView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            buildDefaultDragHandles: false,
                            itemCount: _steps.length,
                            onReorderItem: _reorder,
                            onReorderStart: (_) => NomadHaptics.ticked(),
                            // The step being carried: lifted, a little larger, its edge in the accent.
                            proxyDecorator: (child, _, animation) => AnimatedBuilder(
                              animation: animation,
                              builder: (context, child) {
                                final t = Curves.easeOut.transform(animation.value);
                                return Transform.scale(
                                  scale: 1 + 0.03 * t,
                                  child: Material(
                                    color: c.surfaceRaised,
                                    elevation: 8 * t,
                                    shadowColor: const Color(0x66000000),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                      side: BorderSide(color: c.accentMeadow.withValues(alpha: t)),
                                    ),
                                    child: child,
                                  ),
                                );
                              },
                              child: child,
                            ),
                            itemBuilder: (context, i) => _StepRow(
                              // The text and its place: two equal steps stay two rows.
                              key: ValueKey('step-$i-${_steps[i]}'),
                              index: i,
                              text: _steps[i],
                              draggable: _steps.length > 1,
                              onRemove: () => setState(() => _steps.removeAt(i)),
                            ),
                          ),
                          const SizedBox(height: 12),
                          NomadTextField(
                            key: _stepKey,
                            label: 'Add a step',
                            controller: _step,
                            error: _stepsErr,
                            hint: 'Sit upright, loosen tight clothing',
                            textCapitalization: TextCapitalization.sentences,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _addStep(),
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: NomadButton.secondary(label: 'Add step', compact: true, onPressed: _addStep),
                          ),
                        ],
                      ),
                      NomadSection(
                        title: 'Emergency',
                        children: [
                          MergeSemantics(
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const NomadText('Show on the SOS screen', spec: NomadTypeTokens.titleM),
                                      NomadText(
                                        'One plan at a time, once reviewed.',
                                        spec: NomadTypeTokens.bodyS,
                                        color: c.inkSecondary,
                                      ),
                                    ],
                                  ),
                                ),
                                Switch(
                                  value: _forEmergency,
                                  activeTrackColor: c.accentMeadow,
                                  onChanged: (v) => setState(() => _forEmergency = v),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              StatusMark(done: reviewedAt != null && !dirty),
                              const SizedBox(width: 12),
                              Expanded(
                                child: NomadText(
                                  reviewedAt != null && !dirty
                                      ? 'Reviewed on ${CareFormat.date(reviewedAt)}.'
                                      : reviewedAt != null
                                      ? 'Changed since its review on ${CareFormat.date(reviewedAt)}. Review it again before it shows in an emergency.'
                                      : 'Not reviewed yet. Read it through (ideally with your doctor), then mark it as reviewed.',
                                  spec: NomadTypeTokens.bodyM,
                                  color: c.inkSecondary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              NomadButton.secondary(
                                label: 'Read it as a responder would',
                                compact: true,
                                onPressed: _steps.isEmpty ? null : _read,
                              ),
                              if (reviewedAt == null || dirty)
                                NomadButton.secondary(
                                  label: "I've checked it. Mark as reviewed",
                                  compact: true,
                                  onPressed: _busy ? null : () => unawaited(_save(reviewed: true)),
                                ),
                            ],
                          ),
                        ],
                      ),
                      // Next to the buttons that cause it, where the eye already is.
                      if (_notice case final n?) ...[const SizedBox(height: 20), NomadNotice(n)],
                      const SizedBox(height: 28),
                      NomadButton(
                        label: 'Save plan',
                        expand: true,
                        loading: _busy,
                        onPressed: () => unawaited(_saveAndLeave()),
                      ),
                      if (saved != null) ...[
                        const SizedBox(height: 8),
                        NomadButton(
                          label: 'Delete plan',
                          variant: NomadButtonVariant.destructive,
                          expand: true,
                          onPressed: () => unawaited(_delete()),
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

class _StepRow extends StatelessWidget {
  const _StepRow({super.key, required this.index, required this.text, required this.onRemove, required this.draggable});

  final int index;
  final String text;
  final bool draggable;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final number = index + 1;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Container(
        decoration: BoxDecoration(
          color: c.surfaceCard,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.lineStrong.withValues(alpha: 0.3)),
        ),
        padding: const EdgeInsets.fromLTRB(10, 4, 0, 4),
        child: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(shape: BoxShape.circle, color: c.accentMeadow.withValues(alpha: 0.18)),
              child: NomadText('$number', spec: NomadTypeTokens.labelM, color: c.accentMeadow),
            ),
            const SizedBox(width: 10),
            Expanded(child: NomadText(text, spec: NomadTypeTokens.bodyM)),
            IconAction(glyph: NomadGlyphs.close, label: 'Remove step $number', onPressed: onRemove),
            if (draggable)
              ReorderableDragStartListener(
                index: index,
                child: Semantics(
                  label: 'Drag step $number to move it',
                  child: SizedBox(width: 44, height: 48, child: Icon(Icons.drag_indicator, color: c.inkTertiary)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
