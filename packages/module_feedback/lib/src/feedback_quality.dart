import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'ai/feedback_ai_widgets.dart';
import 'analytics/quality_analytics.dart';
import 'analytics/quality_analytics_page.dart';
import 'analytics/quality_report_pdf.dart';
import 'ai/feedback_assistant.dart';
import 'feedback_filter_bar.dart';
import 'feedback_models.dart';
import 'feedback_permissions.dart';
import 'feedback_query.dart';
import 'feedback_repository.dart';
import 'feedback_widgets.dart';
import 'service_catalog.dart';
import 'speech/feedback_speech.dart';
import 'speech/spoken_feedback.dart';

class QualityManagementSection extends StatefulWidget {
  const QualityManagementSection({
    super.key,
    required this.repository,
    required this.catalog,
    required this.user,
    required this.permissions,
    this.assistant,
  });

  final FeedbackRepository repository;
  final FeedbackServiceCatalog catalog;
  final NomadSession user;
  final FeedbackPermissionService permissions;

  /// AI response drafts and quality insights; null shows them as unavailable.
  final FeedbackAssistant? assistant;

  @override
  State<QualityManagementSection> createState() => _QualityManagementSectionState();
}

class _QualityManagementSectionState extends State<QualityManagementSection> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this);

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.permissions.canManageQuality(widget.user)) return const _StaffAccessDenied();
    return Column(
      children: [
        TabBar(
          controller: _tabs,
          isScrollable: true,
          tabs: const [
            Tab(text: 'Dashboard'),
            Tab(text: 'Complaints'),
            Tab(text: 'Moderate reviews'),
          ],
          labelColor: context.nomadColors.inkPrimary,
          unselectedLabelColor: context.nomadColors.inkTertiary,
          indicatorColor: context.nomadColors.accentMeadow,
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [
              _QualityDashboard(repository: widget.repository, assistant: widget.assistant),
              _ComplaintAdministration(repository: widget.repository, user: widget.user, assistant: widget.assistant),
              _ReviewModeration(
                repository: widget.repository,
                user: widget.user,
                catalog: widget.catalog,
                assistant: widget.assistant,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _QualityDashboard extends StatefulWidget {
  const _QualityDashboard({required this.repository, this.assistant});

  final FeedbackRepository repository;
  final FeedbackAssistant? assistant;

  @override
  State<_QualityDashboard> createState() => _QualityDashboardState();
}

class _QualityDashboardState extends State<_QualityDashboard> {
  late Future<(List<ServiceReview>, List<Complaint>)> _records;
  QualityPeriod _period = QualityPeriod.all;
  FeedbackServiceType? _service;
  bool _exporting = false;

  void _openAnalytics() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => QualityAnalyticsPage(repository: widget.repository, period: _period, service: _service),
    ),
  );

  Future<void> _downloadReport(List<ServiceReview> reviews, List<Complaint> complaints) async {
    setState(() => _exporting = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final analytics = QualityAnalytics.compute(
        reviews: reviews,
        complaints: complaints,
        period: _period,
        service: _service,
        now: DateTime.now(),
      );
      final saved = await downloadQualityReport(analytics);
      messenger.showSnackBar(
        SnackBar(
          content: Text(saved == null ? 'The report could not be saved on this device.' : 'Report saved to $saved.'),
        ),
      );
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('The report could not be created. Please try again.')));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _records = _load();
    widget.repository.changes.addListener(_refresh);
  }

  @override
  void didUpdateWidget(_QualityDashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      oldWidget.repository.changes.removeListener(_refresh);
      widget.repository.changes.addListener(_refresh);
      _refresh();
    }
  }

  @override
  void dispose() {
    widget.repository.changes.removeListener(_refresh);
    super.dispose();
  }

  Future<(List<ServiceReview>, List<Complaint>)> _load() async {
    final results = await Future.wait<Object>([widget.repository.allReviews(), widget.repository.allComplaints()]);
    return (results[0] as List<ServiceReview>, results[1] as List<Complaint>);
  }

  void _refresh() => setState(() {
    _records = _load();
  });

  String get _selectionLabel => [_period.label, _service?.label ?? 'All services'].join(' · ');

  @override
  Widget build(BuildContext context) => FutureBuilder<(List<ServiceReview>, List<Complaint>)>(
    future: _records,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Center(
          child: NomadText('Could not load quality statistics: ${snapshot.error}', spec: NomadTypeTokens.bodyS),
        );
      }
      if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
      final now = DateTime.now();
      final (allReviews, allComplaints) = snapshot.data!;
      final reviews = [
        for (final review in allReviews)
          if (_period.contains(review.createdAt, now) && (_service == null || review.serviceType == _service)) review,
      ];
      final complaints = [
        for (final complaint in allComplaints)
          if (_period.contains(complaint.createdAt, now) && (_service == null || complaint.serviceType == _service))
            complaint,
      ];
      final data = computeQualityStatistics(reviews, complaints);
      final filtered = _period != QualityPeriod.all || _service != null;
      return ListView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.paddingOf(context).bottom),
        children: [
          const NomadText('Quality dashboard', spec: NomadTypeTokens.titleL),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FeedbackPills(
                  filters: [
                    FeedbackFilter.choice<QualityPeriod>(
                      label: 'Period',
                      values: QualityPeriod.values,
                      value: _period,
                      describe: (period) => period.label,
                      onChanged: (period) => setState(() => _period = period),
                    ),
                    FeedbackFilter.of<FeedbackServiceType>(
                      label: 'Service',
                      values: FeedbackServiceType.values,
                      value: _service,
                      describe: (type) => type.label,
                      onChanged: (type) => setState(() => _service = type),
                    ),
                  ],
                ),
              ),
              if (filtered)
                TextButton(
                  onPressed: () => setState(() {
                    _period = QualityPeriod.all;
                    _service = null;
                  }),
                  style: TextButton.styleFrom(foregroundColor: context.nomadColors.accentMeadow),
                  child: const Text('Reset'),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: NomadButton(
                  key: const Key('quality-open-analytics'),
                  label: 'View analytics',
                  expand: true,
                  onPressed: _openAnalytics,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: NomadButton.secondary(
                  key: const Key('quality-dashboard-report'),
                  label: _exporting ? 'Creating…' : 'PDF report',
                  expand: true,
                  onPressed: _exporting ? null : () => _downloadReport(allReviews, allComplaints),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _StatCard(label: 'Total reviews', value: '${data.totalReviews}'),
              _StatCard(
                label: 'Average rating',
                // No rated review yet: say so instead of a misleading 0.0.
                value: data.ratingDistribution.values.every((n) => n == 0)
                    ? '—'
                    : '${data.averageRating.toStringAsFixed(1)} / 5',
              ),
              _StatCard(label: 'Total complaints', value: '${data.totalComplaints}'),
              _StatCard(label: 'Pending', value: '${data.pendingComplaints}'),
              _StatCard(label: 'In progress', value: '${data.inProgressComplaints}'),
              _StatCard(label: 'Resolved', value: '${data.resolvedComplaints}'),
              _StatCard(label: 'Resolution rate', value: '${(data.resolutionRate * 100).toStringAsFixed(0)}%'),
            ],
          ),
          const SizedBox(height: 20),
          QualityInsightsPanel(
            assistant: widget.assistant,
            reviews: reviews,
            complaints: complaints,
            periodLabel: _selectionLabel,
          ),
          const SizedBox(height: 20),
          const NomadText('Average rating by service', spec: NomadTypeTokens.titleM),
          for (final type in FeedbackServiceType.values)
            if (_service == null || _service == type)
              _RatingServiceRow(type: type, summary: data.ratingsByService[type]!),
          const SizedBox(height: 16),
          const NomadText('Rating distribution', spec: NomadTypeTokens.titleM),
          for (var stars = 5; stars >= 1; stars--)
            _BarRow(
              label: '$stars ★',
              count: data.ratingDistribution[stars] ?? 0,
              maximum: data.ratingDistribution.values.fold<int>(0, (max, count) => count > max ? count : max),
            ),
          const SizedBox(height: 16),
          const NomadText('Most frequent complaint categories', spec: NomadTypeTokens.titleM),
          if (data.complaintsByCategory.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: NomadText(
                'No complaint categories yet.',
                spec: NomadTypeTokens.bodyS,
                color: context.nomadColors.inkSecondary,
              ),
            )
          else
            for (final entry in data.complaintsByCategory.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
              _BarRow(
                label: entry.key,
                count: entry.value,
                maximum: data.complaintsByCategory.values.fold<int>(0, (max, count) => count > max ? count : max),
              ),
          const SizedBox(height: 8),
          NomadText(
            'Showing $_selectionLabel.',
            spec: NomadTypeTokens.labelMicro,
            color: context.nomadColors.inkTertiary,
          ),
        ],
      );
    },
  );
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: (MediaQuery.sizeOf(context).width - 46) / 2,
    child: NomadCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NomadText(label, spec: NomadTypeTokens.labelMicro, color: context.nomadColors.inkTertiary),
          const SizedBox(height: 4),
          NomadText(value, spec: NomadTypeTokens.titleL),
        ],
      ),
    ),
  );
}

class _RatingServiceRow extends StatelessWidget {
  const _RatingServiceRow({required this.type, required this.summary});

  final FeedbackServiceType type;
  final ServiceRatingSummary summary;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Row(
      children: [
        Expanded(child: NomadText(type.label, spec: NomadTypeTokens.bodyS)),
        NomadText(
          summary.count == 0 ? '—' : '${summary.average.toStringAsFixed(1)} (${summary.count})',
          spec: NomadTypeTokens.labelMicro,
        ),
      ],
    ),
  );
}

class _BarRow extends StatelessWidget {
  const _BarRow({required this.label, required this.count, required this.maximum});

  final String label;
  final int count;
  final int maximum;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      children: [
        SizedBox(width: 110, child: NomadText(label, spec: NomadTypeTokens.labelMicro)),
        Expanded(
          child: LinearProgressIndicator(
            value: maximum == 0 ? 0 : count / maximum,
            minHeight: 8,
            borderRadius: BorderRadius.circular(8),
            color: context.nomadColors.accentMeadow,
            backgroundColor: context.nomadColors.surfaceSunken,
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(width: 28, child: NomadText('$count', spec: NomadTypeTokens.labelMicro)),
      ],
    ),
  );
}

class _ComplaintAdministration extends StatefulWidget {
  const _ComplaintAdministration({required this.repository, required this.user, this.assistant});

  final FeedbackRepository repository;
  final NomadSession user;
  final FeedbackAssistant? assistant;

  @override
  State<_ComplaintAdministration> createState() => _ComplaintAdministrationState();
}

class _ComplaintAdministrationState extends State<_ComplaintAdministration> {
  ComplaintQuery _query = const ComplaintQuery();
  List<Complaint> _complaints = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.repository.changes.addListener(_reload);
    _reload();
  }

  @override
  void didUpdateWidget(_ComplaintAdministration oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      oldWidget.repository.changes.removeListener(_reload);
      widget.repository.changes.addListener(_reload);
      _reload();
    }
  }

  @override
  void dispose() {
    widget.repository.changes.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.repository.allComplaints();
      if (mounted) {
        setState(() {
          _complaints = result.toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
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

  @override
  Widget build(BuildContext context) {
    final shown = _query.apply(_complaints, includeTraveler: true);
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.paddingOf(context).bottom),
      children: [
        const NomadText('Complaint administration', spec: NomadTypeTokens.titleL),
        const SizedBox(height: 12),
        FeedbackFilterBar(
          hint: 'Search title, description, service or traveler ID',
          query: _query.text,
          onQueryChanged: (text) => setState(() => _query = _query.copyWith(text: text)),
          noun: 'complaints',
          shown: shown.length,
          total: _complaints.length,
          onClear: () => setState(() => _query = _query.cleared()),
          filters: [
            FeedbackFilter.of<ComplaintStatus>(
              label: 'Status',
              values: ComplaintStatus.values,
              value: _query.status,
              describe: (status) => status.label,
              onChanged: (status) => setState(() => _query = _query.copyWith(status: status)),
            ),
            FeedbackFilter.of<ComplaintPriority>(
              label: 'Priority',
              values: ComplaintPriority.values.reversed.toList(),
              value: _query.priority,
              describe: (priority) => priority.label,
              onChanged: (priority) => setState(() => _query = _query.copyWith(priority: priority)),
            ),
            FeedbackFilter.of<String>(
              label: 'Category',
              values: complaintCategories,
              value: _query.category,
              describe: (category) => category,
              onChanged: (category) => setState(() => _query = _query.copyWith(category: category)),
            ),
            FeedbackFilter.of<FeedbackServiceType>(
              label: 'Service',
              values: FeedbackServiceType.values,
              value: _query.serviceType,
              describe: (type) => type.label,
              onChanged: (type) => setState(() => _query = _query.copyWith(serviceType: type)),
            ),
            FeedbackFilter.sort<ComplaintSort>(
              values: ComplaintSort.values,
              value: _query.sort,
              describe: (sort) => sort.label,
              onChanged: (sort) => setState(() => _query = _query.copyWith(sort: sort)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else if (_error != null)
          NomadErrorCard(message: _error!, actionLabel: 'Try again', onAction: _reload)
        else if (_complaints.isEmpty)
          const NomadEmptyState(
            title: 'No complaints yet.',
            message: 'New complaints from all travelers will appear here.',
          )
        else if (shown.isEmpty)
          const NomadEmptyState(title: 'No complaints match.', message: 'Try other words or clear the filters.')
        else
          for (final complaint in shown)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _AdminComplaintCard(
                key: ValueKey(complaint.id),
                repository: widget.repository,
                complaint: complaint,
                actorId: widget.user.userId,
                assistant: widget.assistant,
                onChanged: _reload,
              ),
            ),
      ],
    );
  }
}

class _AdminComplaintCard extends StatefulWidget {
  const _AdminComplaintCard({
    super.key,
    required this.repository,
    required this.complaint,
    required this.actorId,
    required this.onChanged,
    this.assistant,
  });

  final FeedbackRepository repository;
  final Complaint complaint;
  final String actorId;
  final VoidCallback onChanged;
  final FeedbackAssistant? assistant;

  @override
  State<_AdminComplaintCard> createState() => _AdminComplaintCardState();
}

class _AdminComplaintCardState extends State<_AdminComplaintCard> {
  final _reply = TextEditingController();
  final _note = TextEditingController();
  final _resolution = TextEditingController();
  List<ComplaintMessage> _messages = const [];
  bool _loading = true;
  String? _error;

  Complaint get complaint => widget.complaint;

  @override
  void initState() {
    super.initState();
    widget.repository.changes.addListener(_loadMessages);
    _loadMessages();
  }

  @override
  void didUpdateWidget(_AdminComplaintCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.complaint.id != complaint.id || oldWidget.repository != widget.repository) _loadMessages();
  }

  @override
  void dispose() {
    widget.repository.changes.removeListener(_loadMessages);
    _reply.dispose();
    _note.dispose();
    _resolution.dispose();
    super.dispose();
  }

  Future<void> _loadMessages() async {
    setState(() => _loading = true);
    try {
      final messages = await widget.repository.messagesForStaff(complaint.id);
      if (mounted) {
        setState(() {
          _messages = messages;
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

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
      widget.onChanged();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _send(String text, {required bool internal}) async {
    final now = DateTime.now();
    final message = ComplaintMessage(
      id: '',
      complaintId: complaint.id,
      authorId: widget.actorId,
      authorDisplayName: 'Support',
      message: text,
      messageType: internal ? ComplaintMessageType.internalNote : ComplaintMessageType.publicReply,
      createdAt: now,
      updatedAt: now,
    );
    await _run(
      internal
          ? () => widget.repository.addInternalNote(complaint.id, message)
          : () => widget.repository.addStaffReply(complaint.id, message),
    );
    if (mounted) {
      (internal ? _note : _reply).clear();
    }
  }

  @override
  Widget build(BuildContext context) => NomadCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: NomadText(complaint.title, spec: NomadTypeTokens.titleM)),
            FeedbackStatusBadge(label: complaint.status.label),
          ],
        ),
        const SizedBox(height: 4),
        NomadText(
          '${complaint.serviceType.label} · ${complaint.serviceName} · ${complaint.category}',
          spec: NomadTypeTokens.bodyS,
          color: context.nomadColors.inkSecondary,
        ),
        NomadText(
          'Traveler ${complaint.userId} · ${feedbackDate(complaint.createdAt)}',
          spec: NomadTypeTokens.labelMicro,
          color: context.nomadColors.inkTertiary,
        ),
        const SizedBox(height: 8),
        NomadText(complaint.description, spec: NomadTypeTokens.bodyS),
        const SizedBox(height: 8),
        TranslationPanel(
          // New messages or edits start a fresh translation.
          key: ValueKey('translate-${complaint.id}-${complaint.updatedAt.microsecondsSinceEpoch}-${_messages.length}'),
          assistant: widget.assistant,
          id: 'complaint-${complaint.id}',
          fields: [
            ('Title', complaint.title),
            ('Description', complaint.description),
            if (complaint.resolution case final resolution?) ('Resolution', resolution),
            for (final message in _messages.where((m) => m.messageType == ComplaintMessageType.publicReply))
              (
                'Message from ${message.authorDisplayName.isEmpty ? 'traveler' : message.authorDisplayName}',
                message.message,
              ),
          ],
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<ComplaintStatus>(
          initialValue: complaint.status,
          decoration: const InputDecoration(labelText: 'Status'),
          items: [
            for (final status in ComplaintStatus.values) DropdownMenuItem(value: status, child: Text(status.label)),
          ],
          onChanged: (status) {
            if (status != null) {
              _run(() => widget.repository.updateComplaintStatus(complaint.id, status, actorId: widget.actorId));
            }
          },
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<ComplaintPriority>(
          initialValue: complaint.priority,
          decoration: const InputDecoration(labelText: 'Priority'),
          items: [
            for (final priority in ComplaintPriority.values)
              DropdownMenuItem(value: priority, child: Text(priority.label)),
          ],
          onChanged: (priority) {
            if (priority != null) {
              _run(() => widget.repository.updateComplaintPriority(complaint.id, priority, actorId: widget.actorId));
            }
          },
        ),
        const SizedBox(height: 8),
        NomadText(
          complaint.assignedEmployeeId == null
              ? 'Assignment is unavailable until employee accounts are connected.'
              : 'Assigned to ${complaint.assignedEmployeeId}',
          spec: NomadTypeTokens.labelMicro,
          color: context.nomadColors.inkTertiary,
        ),
        const SizedBox(height: 10),
        if (complaint.status != ComplaintStatus.resolved)
          FeedbackField(
            label: 'Resolution details',
            controller: _resolution,
            required: false,
            dictationId: 'resolution-${complaint.id}',
          ),
        if (complaint.status != ComplaintStatus.resolved) ...[
          const SizedBox(height: 6),
          NomadButton.secondary(
            label: 'Resolve complaint',
            compact: true,
            onPressed: () =>
                _run(() => widget.repository.resolveComplaint(complaint.id, _resolution.text, actorId: widget.actorId)),
          ),
        ],
        if (complaint.status == ComplaintStatus.resolved)
          Wrap(
            spacing: 8,
            children: [
              NomadButton.secondary(
                label: 'Close',
                compact: true,
                onPressed: () => _run(() => widget.repository.closeComplaint(complaint.id, actorId: widget.actorId)),
              ),
              NomadButton.secondary(
                label: 'Reopen',
                compact: true,
                onPressed: () => _run(() => widget.repository.reopenComplaint(complaint.id, actorId: widget.actorId)),
              ),
            ],
          ),
        if (complaint.status == ComplaintStatus.closed)
          NomadButton.secondary(
            label: 'Reopen complaint',
            compact: true,
            onPressed: () => _run(() => widget.repository.reopenComplaint(complaint.id, actorId: widget.actorId)),
          ),
        const SizedBox(height: 10),
        const NomadText('Conversation visible to traveler', spec: NomadTypeTokens.labelMicro),
        if (_loading)
          const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator())
        else
          for (final message in _messages.where((message) => message.messageType == ComplaintMessageType.publicReply))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Expanded(
                    child: NomadText('${message.authorDisplayName}: ${message.message}', spec: NomadTypeTokens.bodyS),
                  ),
                  SpeakButton(
                    id: 'staff-message-${message.id}-${message.createdAt.microsecondsSinceEpoch}',
                    label: 'Read message aloud',
                    text: () => spokenMessage(message),
                    size: 18,
                  ),
                ],
              ),
            ),
        const SizedBox(height: 10),
        ComplaintResponseAssistant(
          assistant: widget.assistant,
          complaint: complaint,
          loadMessages: () => widget.repository.messagesForStaff(complaint.id),
          onUse: (draft) => setState(() => _reply.text = draft),
        ),
        const SizedBox(height: 10),
        FeedbackField(
          label: 'Public reply',
          controller: _reply,
          maxLines: 6,
          required: false,
          dictationId: 'reply-${complaint.id}',
        ),
        const SizedBox(height: 6),
        NomadButton.secondary(
          label: 'Send public reply',
          compact: true,
          onPressed: () => _send(_reply.text, internal: false),
        ),
        const SizedBox(height: 10),
        const NomadText('Internal notes · staff only', spec: NomadTypeTokens.labelMicro),
        for (final message in _messages.where((message) => message.messageType == ComplaintMessageType.internalNote))
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: NomadText(message.message, spec: NomadTypeTokens.bodyS, color: context.nomadColors.inkSecondary),
          ),
        FeedbackField(
          label: 'Internal note',
          controller: _note,
          maxLines: 2,
          required: false,
          dictationId: 'note-${complaint.id}',
        ),
        const SizedBox(height: 6),
        NomadButton.secondary(
          label: 'Add internal note',
          compact: true,
          onPressed: () => _send(_note.text, internal: true),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          NomadText(_error!, spec: NomadTypeTokens.bodyS, color: context.nomadColors.signalSos),
        ],
      ],
    ),
  );
}

class _ReviewModeration extends StatefulWidget {
  const _ReviewModeration({required this.repository, required this.user, required this.catalog, this.assistant});

  final FeedbackRepository repository;
  final NomadSession user;
  final FeedbackServiceCatalog catalog;

  /// Translation of reviews written in other languages.
  final FeedbackAssistant? assistant;

  @override
  State<_ReviewModeration> createState() => _ReviewModerationState();
}

class _ReviewModerationState extends State<_ReviewModeration> {
  List<ServiceReview> _reviews = const [];
  ReviewQuery _query = const ReviewQuery();
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.repository.changes.addListener(_reload);
    _reload();
  }

  @override
  void didUpdateWidget(_ReviewModeration oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      oldWidget.repository.changes.removeListener(_reload);
      widget.repository.changes.addListener(_reload);
      _reload();
    }
  }

  @override
  void dispose() {
    widget.repository.changes.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.repository.allReviews();
      if (mounted) {
        setState(() {
          _reviews = result.toList()..sort((a, b) => b.createdAt.compareTo(a.createdAt));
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

  @override
  Widget build(BuildContext context) {
    final shown = _query.apply(_reviews);
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.paddingOf(context).bottom),
      children: [
        const NomadText('Review moderation', spec: NomadTypeTokens.titleL),
        const SizedBox(height: 10),
        FeedbackFilterBar(
          hint: 'Search title, comment, service or reviewer',
          query: _query.text,
          onQueryChanged: (text) => setState(() => _query = _query.copyWith(text: text)),
          noun: 'reviews',
          shown: shown.length,
          total: _reviews.length,
          onClear: () => setState(() => _query = _query.cleared()),
          filters: [
            FeedbackFilter.of<ReviewModerationStatus>(
              label: 'Status',
              values: ReviewModerationStatus.values,
              value: _query.status,
              describe: (status) => status.label,
              onChanged: (status) => setState(() => _query = _query.copyWith(status: status)),
            ),
            FeedbackFilter.of<int>(
              label: 'Rating',
              values: const [5, 4, 3, 2, 1],
              value: _query.rating,
              describe: (stars) => '$stars star${stars == 1 ? '' : 's'}',
              onChanged: (stars) => setState(() => _query = _query.copyWith(rating: stars)),
            ),
            FeedbackFilter.of<FeedbackServiceType>(
              label: 'Service',
              values: FeedbackServiceType.values,
              value: _query.serviceType,
              describe: (type) => type.label,
              onChanged: (type) => setState(() => _query = _query.copyWith(serviceType: type)),
            ),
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
          const Center(child: CircularProgressIndicator())
        else if (_error != null)
          NomadErrorCard(message: _error!, actionLabel: 'Try again', onAction: _reload)
        else if (_reviews.isEmpty)
          const NomadEmptyState(title: 'No reviews to moderate.', message: 'Traveler reviews will appear here.')
        else if (shown.isEmpty)
          const NomadEmptyState(title: 'No reviews match.', message: 'Try other words or clear the filters.')
        else
          for (final review in shown)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _ModerationCard(
                key: ValueKey(review.id),
                review: review,
                catalog: widget.catalog,
                assistant: widget.assistant,
                onStatusChanged: (status) => _moderate(review, status),
              ),
            ),
      ],
    );
  }

  Future<void> _moderate(ServiceReview review, ReviewModerationStatus status) async {
    try {
      await widget.repository.moderateReview(review.id, status, actorId: widget.user.userId);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }
}

class _ModerationCard extends StatelessWidget {
  const _ModerationCard({
    super.key,
    required this.review,
    required this.catalog,
    required this.onStatusChanged,
    this.assistant,
  });

  final ServiceReview review;
  final FeedbackServiceCatalog catalog;
  final FeedbackAssistant? assistant;
  final ValueChanged<ReviewModerationStatus> onStatusChanged;

  @override
  Widget build(BuildContext context) {
    final serviceName = catalog.find(review.serviceType, review.serviceRef)?.name ?? review.serviceName;
    return NomadCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: NomadText('${review.serviceType.label} · $serviceName', spec: NomadTypeTokens.labelMicro),
              ),
              SpeakButton(id: 'moderate-${review.id}', label: 'Read review aloud', text: () => spokenReview(review)),
            ],
          ),
          const SizedBox(height: 4),
          NomadText(
            '${review.rating} ★ · ${review.reviewerDisplayName} · ${feedbackDate(review.createdAt)}',
            spec: NomadTypeTokens.bodyS,
          ),
          if (review.title.isNotEmpty) ...[
            const SizedBox(height: 5),
            NomadText(review.title, spec: NomadTypeTokens.titleM),
          ],
          const SizedBox(height: 4),
          NomadText(review.comment, spec: NomadTypeTokens.bodyS),
          const SizedBox(height: 8),
          TranslationPanel(
            // A new text (an edit) starts a fresh translation.
            key: ValueKey('translate-${review.id}-${review.updatedAt.microsecondsSinceEpoch}'),
            assistant: assistant,
            id: 'review-${review.id}',
            fields: [('Title', review.title), ('Comment', review.comment)],
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<ReviewModerationStatus>(
            initialValue: review.status,
            // Long labels ("Pending moderation") fit narrow cards.
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Moderation status'),
            items: [
              for (final status in ReviewModerationStatus.values)
                DropdownMenuItem(value: status, child: Text(status.label)),
            ],
            onChanged: (status) {
              if (status != null) onStatusChanged(status);
            },
          ),
        ],
      ),
    );
  }
}

class _StaffAccessDenied extends StatelessWidget {
  const _StaffAccessDenied();

  @override
  Widget build(BuildContext context) => const Center(
    child: Padding(
      padding: EdgeInsets.all(24),
      child: NomadEmptyState(
        title: 'Staff access required.',
        message: 'Quality management is only available to authorized support staff.',
      ),
    ),
  );
}
