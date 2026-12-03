import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../feedback_filter_bar.dart';
import '../feedback_models.dart';
import '../feedback_widgets.dart';
import '../speech/feedback_dictation.dart';
import '../speech/feedback_speech.dart';
import 'feedback_assistant.dart';

/// "✨" header used by every AI panel, so AI help is recognisable.
class _AiHeader extends StatelessWidget {
  const _AiHeader({required this.title, required this.subtitle, this.trailing});

  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.auto_awesome_rounded, size: 20, color: c.accentMeadow),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NomadText(title, spec: NomadTypeTokens.titleM),
              const SizedBox(height: 2),
              NomadText(subtitle, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}

class _AiProblem extends StatelessWidget {
  const _AiProblem(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: NomadText(message, spec: NomadTypeTokens.bodyS, color: context.nomadColors.signalSos),
  );
}

String _problem(Object error) =>
    error is FeedbackAiException ? error.message : 'The AI assistant could not answer right now. Please try again.';

void _copy(BuildContext context, String text, String what) {
  Clipboard.setData(ClipboardData(text: text));
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('$what copied.')));
}

String _count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

const _unavailable = 'AI help isn’t available in this build. Your form works as usual.';

// ---------------------------------------------------------------- review writer

/// Writes a review from the traveler's own notes. The draft is editable and
/// only fills the form on "Use this review"; it never submits anything.
class ReviewWriterPanel extends StatefulWidget {
  const ReviewWriterPanel({
    super.key,
    required this.assistant,
    required this.rating,
    required this.serviceType,
    required this.serviceName,
    required this.onUse,
    this.initialNotes = '',
  });

  final FeedbackAssistant? assistant;

  /// The form's current star rating; the review must match it.
  final int rating;
  final FeedbackServiceType serviceType;
  final String serviceName;
  final String initialNotes;

  /// Fills the review form with the (possibly edited) draft.
  final void Function(String title, String review) onUse;

  @override
  State<ReviewWriterPanel> createState() => _ReviewWriterPanelState();
}

class _ReviewWriterPanelState extends State<ReviewWriterPanel> {
  late final _notes = TextEditingController(text: widget.initialNotes);
  final _draftTitle = TextEditingController();
  final _draft = TextEditingController();
  bool _open = false;
  bool _busy = false;
  bool _hasDraft = false;
  int? _draftRating;
  String? _error;
  FeedbackLanguage _language = FeedbackLanguage.english;
  ReviewStyle _style = ReviewStyle.natural;
  ReviewLength _length = ReviewLength.medium;

  @override
  void dispose() {
    _notes.dispose();
    _draftTitle.dispose();
    _draft.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    final assistant = widget.assistant;
    final notes = _notes.text.trim();
    if (assistant == null) return;
    if (notes.length < 8) {
      setState(() => _error = 'Write a few words about your experience first, e.g. “clean room, slow check-in”.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final draft = await assistant.writeReview(
        ReviewDraftRequest(
          notes: notes,
          rating: widget.rating,
          serviceType: widget.serviceType,
          serviceName: widget.serviceName,
          language: _language,
          style: _style,
          length: _length,
        ),
      );
      if (!mounted) return;
      setState(() {
        _draftTitle.text = draft.title;
        _draft.text = draft.review;
        _draftRating = widget.rating;
        _hasDraft = true;
      });
    } catch (error) {
      if (mounted) setState(() => _error = _problem(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final available = widget.assistant != null;
    return NomadCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            borderRadius: BorderRadius.circular(12),
            child: _AiHeader(
              title: 'Write with AI',
              subtitle: 'Turn quick notes into a clear review. You check it before anything is sent.',
              trailing: Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: c.inkTertiary),
            ),
          ),
          if (_open) ...[
            const SizedBox(height: 12),
            if (!available)
              NomadText(_unavailable, spec: NomadTypeTokens.bodyS, color: c.inkSecondary)
            else ...[
              TextField(
                key: const Key('ai-review-notes'),
                controller: _notes,
                minLines: 2,
                maxLines: 5,
                maxLength: 1500,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'Your notes',
                  hintText: 'Hotel was clean, staff friendly, breakfast wasn’t good, location excellent.',
                  alignLabelWithHint: true,
                  // Say it instead of typing it.
                  suffixIcon: DictationButton(id: 'ai-review-notes', controller: _notes, label: 'Dictate your notes'),
                ),
              ),
              FeedbackPills(
                filters: [
                  FeedbackFilter.choice(
                    label: 'Language',
                    values: FeedbackLanguage.values,
                    value: _language,
                    describe: (v) => v.label,
                    onChanged: (v) => setState(() => _language = v),
                  ),
                  FeedbackFilter.choice(
                    label: 'Style',
                    values: ReviewStyle.values,
                    value: _style,
                    describe: (v) => v.label,
                    onChanged: (v) => setState(() => _style = v),
                  ),
                  FeedbackFilter.choice(
                    label: 'Length',
                    values: ReviewLength.values,
                    value: _length,
                    describe: (v) => v.label,
                    onChanged: (v) => setState(() => _length = v),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              NomadText(
                'Written for your ${widget.rating}-star rating, using only what you wrote.',
                spec: NomadTypeTokens.labelMicro,
                color: c.inkTertiary,
              ),
              const SizedBox(height: 10),
              NomadButton(
                key: const Key('ai-review-generate'),
                label: _busy ? 'Writing…' : (_hasDraft ? 'Regenerate' : 'Generate review'),
                expand: true,
                onPressed: _busy ? null : _generate,
              ),
              if (_error != null) _AiProblem(_error!),
              if (_hasDraft) ...[
                const SizedBox(height: 14),
                if (_draftRating != widget.rating)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: NomadText(
                      'You changed the rating since this draft. Regenerate so the review matches it.',
                      spec: NomadTypeTokens.bodyS,
                      color: c.signalSos,
                    ),
                  ),
                TextField(
                  key: const Key('ai-review-draft-title'),
                  controller: _draftTitle,
                  decoration: const InputDecoration(labelText: 'Suggested title'),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('ai-review-draft'),
                  controller: _draft,
                  minLines: 4,
                  maxLines: 12,
                  decoration: const InputDecoration(
                    labelText: 'Suggested review (you can edit it)',
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    NomadButton(
                      key: const Key('ai-review-use'),
                      label: 'Use this review',
                      compact: true,
                      onPressed: () {
                        widget.onUse(_draftTitle.text.trim(), _draft.text.trim());
                        setState(() => _open = false);
                      },
                    ),
                    NomadButton.secondary(
                      label: 'Copy',
                      compact: true,
                      onPressed: () => _copy(context, _draft.text, 'Review'),
                    ),
                    SpeakButton(
                      id: 'ai-review-draft',
                      label: 'Read suggested review aloud',
                      language: _language.ttsLocale,
                      text: () => [_draftTitle.text, _draft.text].where((t) => t.trim().isNotEmpty).join('. '),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              NomadText(
                'AI drafts are never published automatically. Review it, then press Submit review.',
                spec: NomadTypeTokens.labelMicro,
                color: c.inkTertiary,
              ),
            ],
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- complaint response

/// "✨ Generate AI Response" for an employee: drafts a reply from the complaint
/// and its conversation. The draft only goes into the reply box on request.
class ComplaintResponseAssistant extends StatefulWidget {
  const ComplaintResponseAssistant({
    super.key,
    required this.assistant,
    required this.complaint,
    required this.loadMessages,
    required this.onUse,
  });

  final FeedbackAssistant? assistant;
  final Complaint complaint;

  /// Every message of the complaint (public replies and internal notes).
  final Future<List<ComplaintMessage>> Function() loadMessages;

  /// Puts the (possibly edited) draft into the public reply box.
  final ValueChanged<String> onUse;

  @override
  State<ComplaintResponseAssistant> createState() => _ComplaintResponseAssistantState();
}

class _ComplaintResponseAssistantState extends State<ComplaintResponseAssistant> {
  final _draft = TextEditingController();
  bool _busy = false;
  bool _hasDraft = false;
  String? _error;
  FeedbackLanguage _language = FeedbackLanguage.english;
  ResponseTone _tone = ResponseTone.empathetic;

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    final assistant = widget.assistant;
    if (assistant == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final messages = await widget.loadMessages();
      final response = await assistant.draftComplaintResponse(
        ComplaintResponseRequest(
          complaint: widget.complaint,
          conversation: [
            for (final m in messages)
              if (m.messageType == ComplaintMessageType.publicReply) m,
          ],
          internalNotes: [
            for (final m in messages)
              if (m.messageType == ComplaintMessageType.internalNote) m,
          ],
          language: _language,
          tone: _tone,
        ),
      );
      if (!mounted) return;
      setState(() {
        _draft.text = response;
        _hasDraft = true;
      });
    } catch (error) {
      if (mounted) setState(() => _error = _problem(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    if (widget.assistant == null) {
      return NomadText(_unavailable, spec: NomadTypeTokens.labelMicro, color: c.inkTertiary);
    }
    return DecoratedBox(
      decoration: BoxDecoration(color: c.surfaceSunken, borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _AiHeader(
              title: 'AI response',
              subtitle: 'A draft from the complaint, its conversation and resolution. Check it before sending.',
            ),
            const SizedBox(height: 10),
            FeedbackPills(
              filters: [
                FeedbackFilter.choice(
                  label: 'Language',
                  values: FeedbackLanguage.values,
                  value: _language,
                  describe: (v) => v.label,
                  onChanged: (v) => setState(() => _language = v),
                ),
                FeedbackFilter.choice(
                  label: 'Tone',
                  values: ResponseTone.values,
                  value: _tone,
                  describe: (v) => v.label,
                  onChanged: (v) => setState(() => _tone = v),
                ),
              ],
            ),
            const SizedBox(height: 10),
            NomadButton.secondary(
              key: const Key('ai-complaint-generate'),
              label: _busy ? 'Writing…' : (_hasDraft ? '✨ Regenerate' : '✨ Generate AI Response'),
              expand: true,
              onPressed: _busy ? null : _generate,
            ),
            if (_error != null) _AiProblem(_error!),
            if (_hasDraft) ...[
              const SizedBox(height: 10),
              TextField(
                key: const Key('ai-complaint-draft'),
                controller: _draft,
                minLines: 4,
                maxLines: 12,
                decoration: InputDecoration(
                  labelText: 'Draft reply (you can edit it)',
                  alignLabelWithHint: true,
                  filled: true,
                  fillColor: c.surfaceCard,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  NomadButton(
                    key: const Key('ai-complaint-use'),
                    label: 'Use as reply',
                    compact: true,
                    onPressed: () => widget.onUse(_draft.text.trim()),
                  ),
                  NomadButton.secondary(
                    label: 'Copy',
                    compact: true,
                    onPressed: () => _copy(context, _draft.text, 'Response'),
                  ),
                  SpeakButton(
                    id: 'ai-response-${widget.complaint.id}',
                    label: 'Read AI response aloud',
                    language: _language.ttsLocale,
                    text: () => _draft.text,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              NomadText(
                'Nothing is sent to the traveler until you press Send public reply.',
                spec: NomadTypeTokens.labelMicro,
                color: c.inkTertiary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- quality insights

/// "AI Quality Insights" on the quality dashboard: themes, recurring problems,
/// services to watch and actions, from the records currently shown.
class QualityInsightsPanel extends StatefulWidget {
  const QualityInsightsPanel({
    super.key,
    required this.assistant,
    required this.reviews,
    required this.complaints,
    required this.periodLabel,
  });

  final FeedbackAssistant? assistant;
  final List<ServiceReview> reviews;
  final List<Complaint> complaints;
  final String periodLabel;

  @override
  State<QualityInsightsPanel> createState() => _QualityInsightsPanelState();
}

class _QualityInsightsPanelState extends State<QualityInsightsPanel> {
  QualityInsights? _insights;
  String? _insightsFor;
  bool _busy = false;
  String? _error;
  FeedbackLanguage _language = FeedbackLanguage.english;

  Future<void> _generate() async {
    final assistant = widget.assistant;
    if (assistant == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final insights = await assistant.qualityInsights(
        QualityInsightsRequest(
          reviews: widget.reviews,
          complaints: widget.complaints,
          periodLabel: widget.periodLabel,
          language: _language,
        ),
      );
      if (mounted) {
        setState(() {
          _insights = insights;
          _insightsFor = widget.periodLabel;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = _problem(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final empty = widget.reviews.isEmpty && widget.complaints.isEmpty;
    final insights = _insights;
    return NomadCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _AiHeader(
            title: 'AI Quality Insights',
            subtitle: 'What travelers praise and complain about, and what to fix first.',
          ),
          const SizedBox(height: 12),
          if (widget.assistant == null)
            NomadText(_unavailable, spec: NomadTypeTokens.bodyS, color: c.inkSecondary)
          else ...[
            NomadText(
              'Analyses ${widget.reviews.length} review${widget.reviews.length == 1 ? '' : 's'} and '
              '${widget.complaints.length} complaint${widget.complaints.length == 1 ? '' : 's'} · ${widget.periodLabel}',
              spec: NomadTypeTokens.labelMicro,
              color: c.inkTertiary,
            ),
            const SizedBox(height: 8),
            FeedbackPills(
              filters: [
                FeedbackFilter.choice(
                  label: 'Language',
                  values: FeedbackLanguage.values,
                  value: _language,
                  describe: (v) => v.label,
                  onChanged: (v) => setState(() => _language = v),
                ),
              ],
            ),
            const SizedBox(height: 10),
            NomadButton(
              key: const Key('ai-insights-generate'),
              label: _busy ? 'Analysing…' : (insights == null ? 'Generate insights' : 'Refresh insights'),
              expand: true,
              onPressed: _busy || empty ? null : _generate,
            ),
            if (empty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: NomadText(
                  'There are no reviews or complaints in this selection yet.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkSecondary,
                ),
              ),
            if (_error != null) _AiProblem(_error!),
            if (insights != null) ...[
              const SizedBox(height: 14),
              if (_insightsFor != widget.periodLabel)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: NomadText(
                    'These insights are for “$_insightsFor”. Refresh to analyse the current selection.',
                    spec: NomadTypeTokens.bodyS,
                    color: c.signalSos,
                  ),
                ),
              NomadText(insights.summary, spec: NomadTypeTokens.bodyM),
              _InsightGroup(title: 'Needs attention', icon: Icons.report_problem_outlined, items: insights.issues),
              _InsightGroup(
                title: 'Services to watch',
                icon: Icons.visibility_outlined,
                items: insights.servicesToWatch,
              ),
              _InsightGroup(title: 'What travelers like', icon: Icons.thumb_up_alt_outlined, items: insights.strengths),
              _InsightGroup(
                title: 'Recommended actions',
                icon: Icons.checklist_rounded,
                items: insights.recommendations,
              ),
              const SizedBox(height: 10),
              NomadText(
                'Generated ${feedbackDateTime(insights.generatedAt)} from ${_count(insights.reviewsAnalyzed, 'review')} and '
                '${_count(insights.complaintsAnalyzed, 'complaint')}. AI can be wrong: check the records before acting.',
                spec: NomadTypeTokens.labelMicro,
                color: c.inkTertiary,
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _InsightGroup extends StatelessWidget {
  const _InsightGroup({required this.title, required this.icon, required this.items});

  final String title;
  final IconData icon;
  final List<InsightItem> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final c = context.nomadColors;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: c.inkSecondary),
              const SizedBox(width: 6),
              NomadText(title.toUpperCase(), spec: NomadTypeTokens.labelMicro, color: c.inkSecondary),
            ],
          ),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: DecoratedBox(
                decoration: BoxDecoration(color: c.surfaceSunken, borderRadius: BorderRadius.circular(12)),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: NomadText(item.title, spec: NomadTypeTokens.titleM)),
                          if (item.priority case final priority?)
                            FeedbackStatusBadge(
                              label: '${priority.name[0].toUpperCase()}${priority.name.substring(1)} priority',
                              emphasis: priority == InsightPriority.high,
                            ),
                        ],
                      ),
                      if (item.detail.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        NomadText(item.detail, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                      ],
                      if (item.evidence > 0) ...[
                        const SizedBox(height: 4),
                        NomadText(
                          'Based on ${item.evidence} record${item.evidence == 1 ? '' : 's'}',
                          spec: NomadTypeTokens.labelMicro,
                          color: c.inkTertiary,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- translation

/// "Translate" for staff: the chosen language's version appears under the
/// original (both stay visible), can be read aloud, and is kept per language.
class TranslationPanel extends StatefulWidget {
  const TranslationPanel({super.key, required this.assistant, required this.id, required this.fields});

  final FeedbackAssistant? assistant;

  /// Unique on screen (also names its read-aloud button).
  final String id;

  /// What is translated, each with its label: ('Title', …), ('Comment', …). Empty texts are skipped.
  final List<(String label, String text)> fields;

  @override
  State<TranslationPanel> createState() => _TranslationPanelState();
}

class _TranslationPanelState extends State<TranslationPanel> {
  final _cache = <FeedbackLanguage, Translation>{};
  FeedbackLanguage? _shown;
  FeedbackLanguage? _loading;
  String? _error;

  List<(String, String)> get _fields => [
    for (final (label, text) in widget.fields)
      if (text.trim().isNotEmpty) (label, text),
  ];

  Future<void> _translate(FeedbackLanguage target) async {
    if (_cache.containsKey(target)) return setState(() => _shown = target);
    final assistant = widget.assistant;
    if (assistant == null) return;
    setState(() {
      _loading = target;
      _error = null;
    });
    try {
      final translation = await assistant.translate([for (final (_, text) in _fields) text], target);
      if (!mounted) return;
      setState(() {
        _cache[target] = translation;
        _shown = target;
      });
    } catch (error) {
      if (mounted) setState(() => _error = _problem(error));
    } finally {
      if (mounted) setState(() => _loading = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.assistant == null || _fields.isEmpty) return const SizedBox.shrink();
    final c = context.nomadColors;
    final shown = _shown;
    final translation = shown == null ? null : _cache[shown];
    final fields = _fields;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Wraps on narrow cards and with large text instead of overflowing.
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            PopupMenuButton<FeedbackLanguage>(
              key: Key('translate-${widget.id}'),
              tooltip: 'Translate',
              position: PopupMenuPosition.under,
              enabled: _loading == null,
              onSelected: _translate,
              itemBuilder: (_) => [
                for (final language in FeedbackLanguage.values)
                  CheckedPopupMenuItem(value: language, checked: language == shown, child: Text(language.label)),
              ],
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: shown == null ? c.surfaceCard : c.stateSelectedBg,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: shown == null ? c.lineHairline : c.stateSelectedBg),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.translate_rounded,
                        size: 16,
                        color: shown == null ? c.inkSecondary : c.stateSelectedFg,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: NomadText(
                          _loading != null
                              ? 'Translating…'
                              : (shown == null ? 'Translate' : 'Translated: ${shown.label}'),
                          spec: NomadTypeTokens.bodyS,
                          color: shown == null ? c.inkPrimary : c.stateSelectedFg,
                          maxLines: 1,
                        ),
                      ),
                      Icon(Icons.arrow_drop_down_rounded, size: 20, color: c.inkTertiary),
                    ],
                  ),
                ),
              ),
            ),
            if (shown != null) ...[
              TextButton(
                onPressed: () => setState(() => _shown = null),
                style: TextButton.styleFrom(foregroundColor: c.accentMeadow, visualDensity: VisualDensity.compact),
                child: const Text('Hide'),
              ),
            ],
          ],
        ),
        if (_error != null) _AiProblem(_error!),
        if (shown != null && translation != null) ...[
          const SizedBox(height: 8),
          DecoratedBox(
            decoration: BoxDecoration(color: c.surfaceSunken, borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: NomadText(
                          translation.source == null
                              ? 'Translated to ${shown.englishName} by AI'
                              : 'Translated from ${translation.source} to ${shown.englishName} by AI',
                          spec: NomadTypeTokens.labelMicro,
                          color: c.inkTertiary,
                        ),
                      ),
                      SpeakButton(
                        id: 'translation-${widget.id}-${shown.name}',
                        label: 'Read translation aloud',
                        language: shown.ttsLocale,
                        size: 18,
                        text: () => translation.texts.where((t) => t.trim().isNotEmpty).join('. '),
                      ),
                    ],
                  ),
                  for (var i = 0; i < fields.length && i < translation.texts.length; i++)
                    if (translation.texts[i].trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6, right: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            NomadText(fields[i].$1, spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
                            const SizedBox(height: 2),
                            // Arabic reads right to left.
                            Directionality(
                              textDirection: shown == FeedbackLanguage.arabic ? TextDirection.rtl : TextDirection.ltr,
                              child: NomadText(translation.texts[i], spec: NomadTypeTokens.bodyS),
                            ),
                          ],
                        ),
                      ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
