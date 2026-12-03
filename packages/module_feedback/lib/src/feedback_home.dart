import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'ai/feedback_assistant.dart';
import 'feedback_complaints.dart';
import 'feedback_permissions.dart';
import 'feedback_quality.dart';
import 'feedback_repository.dart';
import 'feedback_reviews.dart';
import 'service_catalog.dart';
import 'speech/feedback_dictation.dart';
import 'speech/feedback_speech.dart';

class FeedbackSupportHome extends StatelessWidget {
  const FeedbackSupportHome({
    super.key,
    required this.session,
    required this.repository,
    required this.permissions,
    this.assistant,
    this.speaker,
    this.dictation,
  });

  final ValueListenable<NomadSession?> session;
  final FeedbackRepository repository;
  final FeedbackPermissionService permissions;

  /// AI writing help and insights (NOMAD server); null turns them off.
  final FeedbackAssistant? assistant;

  /// Reads reviews, replies and status updates aloud; null hides the speaker icons.
  final FeedbackSpeaker? speaker;

  /// Lets travelers and staff dictate reviews, complaints and replies; null hides the microphones.
  final FeedbackDictation? dictation;

  @override
  Widget build(BuildContext context) {
    final catalog = FeedbackServiceCatalog(TravelDataScope.of(context));
    return ValueListenableBuilder<NomadSession?>(
      valueListenable: session,
      builder: (context, currentSession, _) {
        final isStaff = currentSession != null && permissions.canManageQuality(currentSession);
        final sections = <(String, Widget)>[
          (
            'Reviews',
            ReviewsSection(repository: repository, catalog: catalog, user: currentSession, assistant: assistant),
          ),
          ('Complaints', ComplaintsSection(repository: repository, catalog: catalog, user: currentSession)),
          ('Follow-up', ComplaintFollowUpSection(repository: repository, user: currentSession)),
          if (isStaff)
            (
              'Quality',
              QualityManagementSection(
                repository: repository,
                catalog: catalog,
                user: currentSession,
                permissions: permissions,
                assistant: assistant,
              ),
            ),
        ];
        final page = DefaultTabController(
          key: ValueKey(sections.length),
          length: sections.length,
          child: Scaffold(
            body: Material(
              color: context.nomadColors.surfaceGround,
              child: CustomScrollView(
                slivers: [
                  NomadSliverAppBar(
                    kicker: isStaff ? 'TRAVELER & STAFF' : 'TRAVELER SUPPORT',
                    title: 'Feedback & Support',
                    // A tab has nowhere to go back to; opened from another screen, it does.
                    onBack: Navigator.of(context).canPop() ? () => Navigator.of(context).maybePop() : null,
                  ),
                  SliverPersistentHeader(
                    pinned: true,
                    delegate: _FeedbackTabsDelegate(
                      color: context.nomadColors.surfaceGround,
                      tabs: [for (final section in sections) Tab(text: section.$1)],
                    ),
                  ),
                  SliverFillRemaining(
                    hasScrollBody: true,
                    child: TabBarView(children: [for (final section in sections) section.$2]),
                  ),
                ],
              ),
            ),
          ),
        );
        if (speaker == null && dictation == null) return page;
        return FeedbackSpeech(
          speaker: speaker,
          dictation: dictation,
          child: _SilenceOnLeave(speaker: speaker, dictation: dictation, child: page),
        );
      },
    );
  }
}

/// Stops reading and listening when Feedback & Support closes.
class _SilenceOnLeave extends StatefulWidget {
  const _SilenceOnLeave({required this.speaker, required this.dictation, required this.child});

  final FeedbackSpeaker? speaker;
  final FeedbackDictation? dictation;
  final Widget child;

  @override
  State<_SilenceOnLeave> createState() => _SilenceOnLeaveState();
}

class _SilenceOnLeaveState extends State<_SilenceOnLeave> {
  @override
  void dispose() {
    widget.speaker?.stop();
    widget.dictation?.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _FeedbackTabsDelegate extends SliverPersistentHeaderDelegate {
  const _FeedbackTabsDelegate({required this.color, required this.tabs});

  final Color color;
  final List<Widget> tabs;

  @override
  double get minExtent => 52;

  @override
  double get maxExtent => 52;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => Material(
    color: color,
    child: SizedBox(
      height: maxExtent,
      child: TabBar(
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        tabs: tabs,
        labelColor: context.nomadColors.inkPrimary,
        unselectedLabelColor: context.nomadColors.inkTertiary,
        indicatorColor: context.nomadColors.accentMeadow,
        dividerColor: context.nomadColors.lineHairline,
      ),
    ),
  );

  @override
  bool shouldRebuild(_FeedbackTabsDelegate oldDelegate) => color != oldDelegate.color || tabs != oldDelegate.tabs;
}
