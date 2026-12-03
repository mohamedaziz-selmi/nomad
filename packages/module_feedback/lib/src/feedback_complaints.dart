import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'feedback_filter_bar.dart';
import 'feedback_models.dart';
import 'feedback_query.dart';
import 'feedback_repository.dart';
import 'feedback_widgets.dart';
import 'service_catalog.dart';
import 'speech/feedback_speech.dart';
import 'speech/spoken_feedback.dart';

class ComplaintsSection extends StatefulWidget {
  const ComplaintsSection({super.key, required this.repository, required this.catalog, required this.user});

  final FeedbackRepository repository;
  final FeedbackServiceCatalog catalog;
  final NomadSession? user;

  @override
  State<ComplaintsSection> createState() => _ComplaintsSectionState();
}

class _ComplaintsSectionState extends State<ComplaintsSection> {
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
  void didUpdateWidget(ComplaintsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.user?.userId != widget.user?.userId || oldWidget.repository != widget.repository) _reload();
  }

  @override
  void dispose() {
    widget.repository.changes.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    final user = widget.user;
    if (user == null) {
      if (mounted) {
        setState(() {
          _complaints = const [];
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
      final result = await widget.repository.complaintsByUser(user.userId);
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

  Future<void> _newComplaint() async {
    final user = widget.user;
    if (user == null) return;
    final draft = await showNomadSheet<Complaint?>(
      context: context,
      expand: true,
      // A new route: hand it the voice features (dictation) explicitly.
      builder: (_) => FeedbackSpeech.carry(context, _ComplaintForm(user: user, catalog: widget.catalog)),
    );
    if (draft == null || !mounted) return;
    try {
      await widget.repository.createComplaint(draft);
      _message('Your complaint was submitted.');
    } catch (error) {
      _message(error.toString());
    }
  }

  void _message(String value) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));

  @override
  Widget build(BuildContext context) {
    if (widget.user == null) return const _SupportSignInState();
    final shown = _query.apply(_complaints);
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 28 + MediaQuery.paddingOf(context).bottom),
      children: [
        const NomadText('Complaints', spec: NomadTypeTokens.titleL),
        const SizedBox(height: 4),
        NomadText(
          'Tell us what happened. Your complaint will be linked to the selected booking or plan.',
          spec: NomadTypeTokens.bodyS,
          color: context.nomadColors.inkSecondary,
        ),
        const SizedBox(height: 14),
        NomadButton(label: 'Submit a complaint', onPressed: _newComplaint),
        const SizedBox(height: 16),
        if (_complaints.isNotEmpty) ...[
          FeedbackFilterBar(
            hint: 'Search title, description, service or category',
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
              FeedbackFilter.of<ComplaintPriority>(
                label: 'Priority',
                values: ComplaintPriority.values.reversed.toList(),
                value: _query.priority,
                describe: (priority) => priority.label,
                onChanged: (priority) => setState(() => _query = _query.copyWith(priority: priority)),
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
        ],
        if (_loading)
          const Center(
            child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator()),
          )
        else if (_error != null)
          NomadErrorCard(message: _error!, actionLabel: 'Try again', onAction: _reload)
        else if (_complaints.isEmpty)
          const NomadEmptyState(
            title: 'No complaints yet.',
            message: 'Complaints you submit appear here with their current status and last update.',
          )
        else if (shown.isEmpty)
          const NomadEmptyState(title: 'No complaints match.', message: 'Try other words or clear the filters.')
        else
          for (final complaint in shown)
            _ComplaintCard(
              complaint: complaint,
              onTap: () => _openComplaint(context, widget.repository, complaint, widget.user!),
            ),
      ],
    );
  }
}

class ComplaintFollowUpSection extends StatefulWidget {
  const ComplaintFollowUpSection({super.key, required this.repository, required this.user});

  final FeedbackRepository repository;
  final NomadSession? user;

  @override
  State<ComplaintFollowUpSection> createState() => _ComplaintFollowUpSectionState();
}

class _ComplaintFollowUpSectionState extends State<ComplaintFollowUpSection> {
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
  void didUpdateWidget(ComplaintFollowUpSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.user?.userId != widget.user?.userId || oldWidget.repository != widget.repository) _reload();
  }

  @override
  void dispose() {
    widget.repository.changes.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    final user = widget.user;
    if (user == null) {
      if (mounted) {
        setState(() {
          _complaints = const [];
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
      final result = await widget.repository.complaintsByUser(user.userId);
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
    if (widget.user == null) return const _SupportSignInState();
    final shown = _query.apply(_complaints);
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 28 + MediaQuery.paddingOf(context).bottom),
      children: [
        const NomadText('Complaint Follow-up', spec: NomadTypeTokens.titleL),
        const SizedBox(height: 4),
        NomadText(
          'Open a complaint to read support replies, view status updates or send a follow-up.',
          spec: NomadTypeTokens.bodyS,
          color: context.nomadColors.inkSecondary,
        ),
        const SizedBox(height: 16),
        if (_complaints.isNotEmpty) ...[
          FeedbackFilterBar(
            hint: 'Search your complaints',
            query: _query.text,
            onQueryChanged: (text) => setState(() => _query = _query.copyWith(text: text)),
            noun: 'complaints',
            shown: shown.length,
            total: _complaints.length,
            onClear: () => setState(() => _query = _query.cleared()),
            filters: [
              FeedbackFilter.of<ComplaintStage>(
                label: 'Show',
                values: ComplaintStage.values,
                value: _query.stage,
                describe: (stage) => stage.label,
                onChanged: (stage) => setState(() => _query = _query.copyWith(stage: stage)),
              ),
              FeedbackFilter.of<FeedbackServiceType>(
                label: 'Service',
                values: FeedbackServiceType.values,
                value: _query.serviceType,
                describe: (type) => type.label,
                onChanged: (type) => setState(() => _query = _query.copyWith(serviceType: type)),
              ),
              FeedbackFilter.of<String>(
                label: 'Category',
                values: complaintCategories,
                value: _query.category,
                describe: (category) => category,
                onChanged: (category) => setState(() => _query = _query.copyWith(category: category)),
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
        ],
        if (_loading)
          const Center(
            child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator()),
          )
        else if (_error != null)
          NomadErrorCard(message: _error!, actionLabel: 'Try again', onAction: _reload)
        else if (_complaints.isEmpty)
          const NomadEmptyState(
            title: 'Nothing to follow up yet.',
            message: 'Your complaint conversation and status history will appear here.',
          )
        else if (shown.isEmpty)
          const NomadEmptyState(title: 'No complaints match.', message: 'Try other words or clear the filters.')
        else
          for (final complaint in shown)
            _ComplaintCard(
              complaint: complaint,
              onTap: () => _openComplaint(context, widget.repository, complaint, widget.user!),
            ),
      ],
    );
  }
}

class _ComplaintForm extends StatefulWidget {
  const _ComplaintForm({required this.user, required this.catalog});

  final NomadSession user;
  final FeedbackServiceCatalog catalog;

  @override
  State<_ComplaintForm> createState() => _ComplaintFormState();
}

class _ComplaintFormState extends State<_ComplaintForm> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _descriptionFocus = FocusNode();
  FeedbackServiceType _type = FeedbackServiceType.travelPack;
  String? _serviceRef;
  String _category = complaintCategories.first;

  @override
  void initState() {
    super.initState();
    _serviceRef = widget.catalog.optionsFor(_type).firstOrNull?.ref;
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _descriptionFocus.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final service = widget.catalog.find(_type, _serviceRef ?? '');
    if (service == null) return;
    final now = DateTime.now();
    Navigator.of(context).pop(
      Complaint(
        id: 'complaint-${now.microsecondsSinceEpoch}',
        userId: widget.user.userId,
        serviceType: service.type,
        serviceRef: service.ref,
        serviceName: service.name,
        category: _category,
        title: _title.text.trim(),
        description: _description.text.trim(),
        priority: ComplaintPriority.medium,
        status: ComplaintStatus.pending,
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final options = widget.catalog.optionsFor(_type);
    return SafeArea(
      child: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            const NomadText('Submit a complaint', spec: NomadTypeTokens.titleL),
            const SizedBox(height: 12),
            FeedbackServicePicker(
              type: _type,
              selectedRef: _serviceRef,
              catalog: widget.catalog,
              onChanged: (type, option) => setState(() {
                _type = type;
                _serviceRef = option?.ref;
              }),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _category,
              decoration: const InputDecoration(labelText: 'Complaint category'),
              items: [
                for (final category in complaintCategories)
                  DropdownMenuItem(
                    value: category,
                    child: Text(category, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _category = value);
              },
            ),
            const SizedBox(height: 12),
            FeedbackField(
              key: const Key('complaint-title'),
              label: 'Complaint title',
              controller: _title,
              dictationId: 'complaint-title',
              textInputAction: TextInputAction.next,
              onFieldSubmitted: (_) => _descriptionFocus.requestFocus(),
            ),
            const SizedBox(height: 12),
            FeedbackField(
              key: const Key('complaint-description'),
              label: 'Describe what happened',
              controller: _description,
              dictationId: 'complaint-description',
              maxLines: 4,
              focusNode: _descriptionFocus,
            ),
            const SizedBox(height: 16),
            NomadButton(label: 'Send complaint', expand: true, onPressed: options.isEmpty ? null : _submit),
          ],
        ),
      ),
    );
  }
}

class _ComplaintCard extends StatelessWidget {
  const _ComplaintCard({required this.complaint, required this.onTap});

  final Complaint complaint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.nomadColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: NomadCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: NomadText(complaint.title, spec: NomadTypeTokens.titleM)),
                  FeedbackStatusBadge(
                    label: complaint.status.label,
                    emphasis: complaint.status == ComplaintStatus.inProgress,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              NomadText(
                '${complaint.serviceType.label} · ${complaint.serviceName}',
                spec: NomadTypeTokens.bodyS,
                color: colors.inkSecondary,
              ),
              const SizedBox(height: 4),
              NomadText(
                '${complaint.category} · Submitted ${feedbackDate(complaint.createdAt)}',
                spec: NomadTypeTokens.labelMicro,
                color: colors.inkTertiary,
              ),
              const SizedBox(height: 3),
              NomadText(
                'Updated ${feedbackDate(complaint.updatedAt)}',
                spec: NomadTypeTokens.labelMicro,
                color: colors.inkTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ComplaintDetails extends StatefulWidget {
  const _ComplaintDetails({required this.repository, required this.complaint, required this.user});

  final FeedbackRepository repository;
  final Complaint complaint;
  final NomadSession user;

  @override
  State<_ComplaintDetails> createState() => _ComplaintDetailsState();
}

class _ComplaintDetailsState extends State<_ComplaintDetails> {
  final _message = TextEditingController();
  List<ComplaintMessage> _messages = const [];
  List<ComplaintHistory> _history = const [];
  Complaint? _complaint;
  bool _loading = true;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _complaint = widget.complaint;
    widget.repository.changes.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    widget.repository.changes.removeListener(_reload);
    _message.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await Future.wait<Object?>([
        widget.repository.complaintById(widget.complaint.id),
        widget.repository.messagesForTraveler(widget.complaint.id, requesterId: widget.user.userId),
        widget.repository.historyForTraveler(widget.complaint.id, requesterId: widget.user.userId),
      ]);
      if (!mounted) return;
      setState(() {
        _complaint = result[0] as Complaint? ?? widget.complaint;
        _messages = result[1] as List<ComplaintMessage>;
        _history = result[2] as List<ComplaintHistory>;
        _loading = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _send() async {
    final text = _message.text.trim();
    if (text.isEmpty) {
      setState(() => _error = 'Enter a message before sending.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.repository.addTravelerMessage(
        widget.complaint.id,
        ComplaintMessage(
          id: '',
          complaintId: widget.complaint.id,
          authorId: widget.user.userId,
          authorDisplayName: widget.user.displayName,
          message: text,
          messageType: ComplaintMessageType.publicReply,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );
      _message.clear();
      await _reload();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final complaint = _complaint ?? widget.complaint;
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          NomadText(complaint.title, spec: NomadTypeTokens.titleL),
          const SizedBox(height: 8),
          Row(
            children: [
              FeedbackStatusBadge(
                label: complaint.status.label,
                emphasis: complaint.status == ComplaintStatus.inProgress,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: NomadText(
                  '${complaint.category} · ${feedbackDate(complaint.createdAt)}',
                  spec: NomadTypeTokens.labelMicro,
                  color: context.nomadColors.inkTertiary,
                ),
              ),
              SpeakButton(
                id: 'status-${complaint.id}',
                label: 'Read status aloud',
                text: () => spokenStatus(complaint, [for (final entry in _history.reversed) _historyLabel(entry)]),
              ),
            ],
          ),
          const SizedBox(height: 12),
          NomadCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                NomadText('${complaint.serviceType.label} · ${complaint.serviceName}', spec: NomadTypeTokens.titleM),
                const SizedBox(height: 8),
                NomadText(complaint.description, spec: NomadTypeTokens.bodyS),
                const SizedBox(height: 6),
                NomadText('Last updated ${feedbackDateTime(complaint.updatedAt)}', spec: NomadTypeTokens.labelMicro),
              ],
            ),
          ),
          if (complaint.resolution != null) ...[
            const SizedBox(height: 10),
            NomadCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(child: NomadText('Resolution', spec: NomadTypeTokens.titleM)),
                      SpeakButton(
                        id: 'resolution-${complaint.id}',
                        label: 'Read resolution aloud',
                        text: () => spokenResolution(complaint),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  NomadText(complaint.resolution!, spec: NomadTypeTokens.bodyS),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          const NomadText('Conversation', spec: NomadTypeTokens.titleM),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: NomadText(_error!, spec: NomadTypeTokens.bodyS, color: context.nomadColors.signalSos),
            )
          else if (_messages.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: NomadText(
                'No public replies yet.',
                spec: NomadTypeTokens.bodyS,
                color: context.nomadColors.inkSecondary,
              ),
            )
          else
            for (final message in _messages)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: NomadCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: NomadText(
                              message.authorDisplayName.isEmpty ? 'Support' : message.authorDisplayName,
                              spec: NomadTypeTokens.labelMicro,
                            ),
                          ),
                          NomadText(feedbackDateTime(message.createdAt), spec: NomadTypeTokens.labelMicro),
                          SpeakButton(
                            id: 'message-${message.id}-${message.createdAt.microsecondsSinceEpoch}',
                            label: 'Read message aloud',
                            text: () => spokenMessage(message),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      NomadText(message.message, spec: NomadTypeTokens.bodyS),
                    ],
                  ),
                ),
              ),
          const SizedBox(height: 14),
          const NomadText('Status history', spec: NomadTypeTokens.titleM),
          for (final entry in _history)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.circle, size: 8, color: context.nomadColors.accentMeadow),
                  const SizedBox(width: 8),
                  Expanded(
                    child: NomadText(
                      '${_historyLabel(entry)} · ${feedbackDateTime(entry.createdAt)}',
                      spec: NomadTypeTokens.bodyS,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          if (complaint.status.allowsTravelerMessage) ...[
            FeedbackField(
              label: 'Send a message',
              controller: _message,
              maxLines: 3,
              required: false,
              dictationId: 'complaint-message',
            ),
            const SizedBox(height: 8),
            NomadButton(
              label: _sending ? 'Sending…' : 'Send follow-up',
              expand: true,
              onPressed: _sending ? null : _send,
            ),
          ] else
            NomadText(
              'This complaint is ${complaint.status.label.toLowerCase()}; follow-up messages are closed.',
              spec: NomadTypeTokens.bodyS,
              color: context.nomadColors.inkSecondary,
            ),
        ],
      ),
    );
  }

  String _historyLabel(ComplaintHistory entry) => switch (entry.actionType) {
    ComplaintHistoryAction.created => 'Complaint submitted',
    ComplaintHistoryAction.statusChanged ||
    ComplaintHistoryAction.resolved ||
    ComplaintHistoryAction.closed ||
    ComplaintHistoryAction.reopened => 'Status: ${entry.oldValue ?? '—'} → ${entry.newValue ?? '—'}',
    ComplaintHistoryAction.assigned => 'Assigned to support',
    ComplaintHistoryAction.priorityChanged => 'Priority updated',
    ComplaintHistoryAction.publicReplyAdded => 'Public reply added',
    ComplaintHistoryAction.internalNoteAdded => 'Support updated the complaint',
  };
}

void _openComplaint(BuildContext context, FeedbackRepository repository, Complaint complaint, NomadSession user) {
  showNomadSheet<void>(
    context: context,
    expand: true,
    builder: (_) =>
        FeedbackSpeech.carry(context, _ComplaintDetails(repository: repository, complaint: complaint, user: user)),
  );
}

class _SupportSignInState extends StatelessWidget {
  const _SupportSignInState();

  @override
  Widget build(BuildContext context) => const Center(
    child: Padding(
      padding: EdgeInsets.all(24),
      child: NomadEmptyState(title: 'Sign in required.', message: 'Sign in to submit a complaint or contact support.'),
    ),
  );
}
