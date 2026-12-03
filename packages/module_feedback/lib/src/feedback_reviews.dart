import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'ai/feedback_ai_widgets.dart';
import 'ai/feedback_assistant.dart';
import 'feedback_filter_bar.dart';
import 'feedback_models.dart';
import 'feedback_query.dart';
import 'feedback_repository.dart';
import 'feedback_widgets.dart';
import 'service_catalog.dart';
import 'speech/feedback_speech.dart';
import 'speech/spoken_feedback.dart';

class ReviewsSection extends StatefulWidget {
  const ReviewsSection({
    super.key,
    required this.repository,
    required this.catalog,
    required this.user,
    this.assistant,
  });

  final FeedbackRepository repository;
  final FeedbackServiceCatalog catalog;
  final NomadSession? user;

  /// AI review writing; null hides it behind an "unavailable" note.
  final FeedbackAssistant? assistant;

  @override
  State<ReviewsSection> createState() => _ReviewsSectionState();
}

class _ReviewsSectionState extends State<ReviewsSection> {
  FeedbackServiceType _type = FeedbackServiceType.travelPack;
  String? _serviceRef;
  bool _showMyReviews = false;
  ReviewQuery _query = const ReviewQuery();
  List<ServiceReview> _reviews = const [];
  ServiceRatingSummary _rating = const ServiceRatingSummary(average: 0, count: 0);
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _serviceRef = widget.catalog.optionsFor(_type).firstOrNull?.ref;
    widget.repository.changes.addListener(_onRepositoryChanged);
    _reload();
  }

  @override
  void didUpdateWidget(ReviewsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.user?.userId != widget.user?.userId || oldWidget.repository != widget.repository) _reload();
  }

  @override
  void dispose() {
    widget.repository.changes.removeListener(_onRepositoryChanged);
    super.dispose();
  }

  void _onRepositoryChanged() => _reload();

  Future<void> _reload() async {
    final user = widget.user;
    if (user == null) {
      if (mounted) {
        setState(() {
          _reviews = const [];
          _rating = const ServiceRatingSummary(average: 0, count: 0);
          _loading = false;
        });
      }
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (_showMyReviews) {
        final reviews = await widget.repository.reviewsByUser(user.userId);
        if (mounted) {
          setState(() {
            _reviews = reviews.reversed.toList();
            _loading = false;
          });
        }
        return;
      }
      final ref = _serviceRef;
      if (ref == null) {
        if (mounted) {
          setState(() {
            _reviews = const [];
            _rating = const ServiceRatingSummary(average: 0, count: 0);
            _loading = false;
          });
        }
        return;
      }
      final results = await Future.wait<Object>([
        widget.repository.reviewsForService(_type, ref, viewerId: user.userId),
        widget.repository.serviceRating(_type, ref),
      ]);
      if (mounted) {
        setState(() {
          _reviews = (results[0] as List<ServiceReview>).reversed.toList();
          _rating = results[1] as ServiceRatingSummary;
          _loading = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _editReview({FeedbackServiceOption? service, ServiceReview? existing}) async {
    final user = widget.user;
    final selected = service ?? _serviceForReview(existing!);
    final saved = await showNomadSheet<ServiceReview>(
      context: context,
      expand: true,
      // The sheet is a new route: hand it the reader explicitly.
      builder: (_) => FeedbackSpeech.carry(
        context,
        _ReviewForm(user: user!, service: selected, existing: existing, assistant: widget.assistant),
      ),
    );
    if (saved == null || !mounted) return;
    try {
      await widget.repository.saveReview(saved);
      _showMessage(existing == null ? 'Review submitted for moderation.' : 'Review updated.');
    } catch (error) {
      _showMessage(error.toString());
    }
  }

  FeedbackServiceOption _serviceForReview(ServiceReview review) =>
      widget.catalog.find(review.serviceType, review.serviceRef) ??
      FeedbackServiceOption(
        type: review.serviceType,
        ref: review.serviceRef,
        name: review.serviceName,
        details: review.serviceType.label,
      );

  Future<void> _deleteReview(ServiceReview review) async {
    final confirm = await showNomadDialog<bool>(
      context: context,
      title: 'Delete review?',
      body: 'This review will be removed from your account.',
      primaryLabel: 'Delete',
      onPrimary: () => Navigator.of(context).pop(true),
      secondaryLabel: 'Keep',
      onSecondary: () => Navigator.of(context).pop(false),
    );
    if (confirm != true || !mounted) return;
    try {
      await widget.repository.deleteReview(review.id, requesterId: widget.user!.userId);
    } catch (error) {
      _showMessage(error.toString());
    }
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    if (user == null) return const _SignedOutState();
    final options = widget.catalog.optionsFor(_type);
    final selected = options.where((option) => option.ref == _serviceRef).firstOrNull;
    final shown = _query.apply(_reviews);
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 28 + MediaQuery.paddingOf(context).bottom),
      children: [
        const NomadText('Reviews & Feedback', spec: NomadTypeTokens.titleL),
        const SizedBox(height: 4),
        NomadText(
          'Rate a service you have used. Your review stays linked to its original booking or plan.',
          spec: NomadTypeTokens.bodyS,
          color: context.nomadColors.inkSecondary,
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          children: [
            _ViewChip(
              label: 'Selected service',
              selected: !_showMyReviews,
              onTap: () {
                setState(() {
                  _showMyReviews = false;
                  _query = _query.copyWith(status: null, serviceType: null);
                });
                _reload();
              },
            ),
            _ViewChip(
              label: 'My Reviews',
              selected: _showMyReviews,
              onTap: () {
                setState(() => _showMyReviews = true);
                _reload();
              },
            ),
          ],
        ),
        if (!_showMyReviews) ...[
          const SizedBox(height: 16),
          FeedbackServicePicker(
            type: _type,
            selectedRef: _serviceRef,
            catalog: widget.catalog,
            onChanged: (type, option) {
              setState(() {
                _type = type;
                _serviceRef = option?.ref;
              });
              _reload();
            },
          ),
          const SizedBox(height: 12),
          // No rating yet: the list below already says so, once.
          if (selected != null && _rating.count > 0)
            NomadCard(
              child: Row(
                children: [
                  Icon(Icons.star_rounded, color: context.nomadColors.accentMeadow),
                  const SizedBox(width: 8),
                  Expanded(
                    child: NomadText(
                      '${_rating.average.toStringAsFixed(1)} / 5 · ${_rating.count} visible review${_rating.count == 1 ? '' : 's'}',
                      spec: NomadTypeTokens.bodyM,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          if (selected != null)
            NomadButton(
              label: 'Write a review',
              onPressed: () => _editReview(service: selected),
            ),
        ],
        const SizedBox(height: 16),
        if (_reviews.isNotEmpty)
          FeedbackFilterBar(
            hint: 'Search title, comment, service or reviewer',
            query: _query.text,
            onQueryChanged: (text) => setState(() => _query = _query.copyWith(text: text)),
            noun: 'reviews',
            shown: shown.length,
            total: _reviews.length,
            onClear: () => setState(() => _query = _query.cleared()),
            filters: [
              FeedbackFilter.of<int>(
                label: 'Rating',
                values: const [5, 4, 3, 2, 1],
                value: _query.rating,
                describe: (stars) => '$stars star${stars == 1 ? '' : 's'}',
                onChanged: (stars) => setState(() => _query = _query.copyWith(rating: stars)),
              ),
              if (_showMyReviews) ...[
                FeedbackFilter.of<FeedbackServiceType>(
                  label: 'Service',
                  values: FeedbackServiceType.values,
                  value: _query.serviceType,
                  describe: (type) => type.label,
                  onChanged: (type) => setState(() => _query = _query.copyWith(serviceType: type)),
                ),
                FeedbackFilter.of<ReviewModerationStatus>(
                  label: 'Status',
                  values: ReviewModerationStatus.values,
                  value: _query.status,
                  describe: (status) => status.label,
                  onChanged: (status) => setState(() => _query = _query.copyWith(status: status)),
                ),
              ],
              FeedbackFilter.sort<ReviewSort>(
                values: ReviewSort.values,
                value: _query.sort,
                describe: (sort) => sort.label,
                onChanged: (sort) => setState(() => _query = _query.copyWith(sort: sort)),
              ),
            ],
          ),
        const SizedBox(height: 12),
        if (_loading)
          const Center(
            child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator()),
          )
        else if (_error != null)
          NomadErrorCard(message: _error!, actionLabel: 'Try again', onAction: _reload)
        else if (_reviews.isNotEmpty && shown.isEmpty)
          const NomadEmptyState(title: 'No reviews match.', message: 'Try other words or clear the filters.')
        else if (_reviews.isEmpty)
          NomadEmptyState(
            title: _showMyReviews ? 'No reviews from you yet.' : 'No reviews to show yet.',
            message: _showMyReviews
                ? 'Your reviews across stays, transport, trips and packs will appear here.'
                : 'Published reviews and your own reviews for this service will appear here.',
          )
        else
          for (final review in shown)
            _ReviewCard(
              review: review,
              isOwner: review.userId == user.userId,
              onEdit: () => _editReview(existing: review),
              onDelete: () => _deleteReview(review),
            ),
      ],
    );
  }
}

class _ReviewForm extends StatefulWidget {
  const _ReviewForm({required this.user, required this.service, this.existing, this.assistant});

  final NomadSession user;
  final FeedbackServiceOption service;
  final ServiceReview? existing;
  final FeedbackAssistant? assistant;

  @override
  State<_ReviewForm> createState() => _ReviewFormState();
}

class _ReviewFormState extends State<_ReviewForm> {
  final _formKey = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.existing?.title);
  late final _comment = TextEditingController(text: widget.existing?.comment);
  final _commentFocus = FocusNode();
  int _rating = 5;

  @override
  void initState() {
    super.initState();
    _rating = widget.existing?.rating ?? 5;
  }

  @override
  void dispose() {
    _title.dispose();
    _comment.dispose();
    _commentFocus.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false) || _rating < 1 || _rating > 5) return;
    final now = DateTime.now();
    final review = ServiceReview(
      id: widget.existing?.id ?? 'review-${now.microsecondsSinceEpoch}',
      userId: widget.user.userId,
      reviewerDisplayName: widget.user.displayName,
      serviceType: widget.service.type,
      serviceRef: widget.service.ref,
      serviceName: widget.service.name,
      rating: _rating,
      title: _title.text.trim(),
      comment: _comment.text.trim(),
      status: ReviewModerationStatus.pending,
      createdAt: widget.existing?.createdAt ?? now,
      updatedAt: now,
    );
    Navigator.of(context).pop(review);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          NomadText(widget.existing == null ? 'Write a review' : 'Edit your review', spec: NomadTypeTokens.titleL),
          const SizedBox(height: 6),
          NomadText('${widget.service.type.label} · ${widget.service.name}', spec: NomadTypeTokens.bodyS),
          const SizedBox(height: 12),
          StarRatingInput(rating: _rating, onChanged: (value) => setState(() => _rating = value)),
          const SizedBox(height: 8),
          ReviewWriterPanel(
            assistant: widget.assistant,
            rating: _rating,
            serviceType: widget.service.type,
            serviceName: widget.service.name,
            initialNotes: widget.existing?.comment ?? '',
            onUse: (title, review) => setState(() {
              if (title.isNotEmpty) _title.text = title;
              _comment.text = review;
            }),
          ),
          const SizedBox(height: 12),
          FeedbackField(
            key: const Key('review-title'),
            label: 'Title (optional)',
            controller: _title,
            dictationId: 'review-title',
            required: false,
            textInputAction: TextInputAction.next,
            onFieldSubmitted: (_) => _commentFocus.requestFocus(),
          ),
          const SizedBox(height: 12),
          FeedbackField(
            key: const Key('review-comment'),
            label: 'Comment',
            controller: _comment,
            dictationId: 'review-comment',
            maxLines: 4,
            focusNode: _commentFocus,
          ),
          const SizedBox(height: 16),
          NomadButton(label: 'Submit review', expand: true, onPressed: _submit),
        ],
      ),
    ),
  );
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({required this.review, required this.isOwner, required this.onEdit, required this.onDelete});

  final ServiceReview review;
  final bool isOwner;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = context.nomadColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: NomadCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: NomadText(
                    '${review.serviceType.label} · ${review.serviceName}',
                    spec: NomadTypeTokens.labelMicro,
                  ),
                ),
                if (review.status != ReviewModerationStatus.published) FeedbackStatusBadge(label: review.status.label),
                SpeakButton(id: 'review-${review.id}', label: 'Read review aloud', text: () => spokenReview(review)),
              ],
            ),
            const SizedBox(height: 5),
            Row(
              children: [
                for (var star = 1; star <= 5; star++)
                  Icon(
                    star <= review.rating ? Icons.star_rounded : Icons.star_outline_rounded,
                    size: 18,
                    color: colors.accentMeadow,
                  ),
                const SizedBox(width: 8),
                Expanded(
                  child: NomadText(
                    review.reviewerDisplayName.isEmpty ? 'Traveler' : review.reviewerDisplayName,
                    spec: NomadTypeTokens.labelMicro,
                    color: colors.inkTertiary,
                  ),
                ),
                NomadText(feedbackDate(review.createdAt), spec: NomadTypeTokens.labelMicro, color: colors.inkTertiary),
              ],
            ),
            if (review.title.isNotEmpty) ...[
              const SizedBox(height: 8),
              NomadText(review.title, spec: NomadTypeTokens.titleM),
            ],
            if (review.comment.isNotEmpty) ...[
              const SizedBox(height: 4),
              NomadText(review.comment, spec: NomadTypeTokens.bodyS, color: colors.inkSecondary),
            ],
            if (isOwner) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [
                  NomadButton.secondary(label: 'Edit', compact: true, onPressed: onEdit),
                  NomadButton.secondary(label: 'Delete', compact: true, onPressed: onDelete),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ViewChip extends StatelessWidget {
  const _ViewChip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ChoiceChip(label: Text(label), selected: selected, onSelected: (_) => onTap());
}

class _SignedOutState extends StatelessWidget {
  const _SignedOutState();

  @override
  Widget build(BuildContext context) => const Center(
    child: Padding(
      padding: EdgeInsets.all(24),
      child: NomadEmptyState(
        title: 'Sign in required.',
        message: 'Sign in to send feedback or follow up on a complaint.',
      ),
    ),
  );
}
