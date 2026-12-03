import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'group_chat.dart' show GroupChatPage, GroupTranslator;
import 'group_links.dart';
import 'groups_detail.dart';
import 'groups_map.dart';
import 'models.dart';
import 'qr_scanner.dart';
import 'repository.dart';
import 'services.dart';

/// First letter for an avatar; never throws on an empty name.
String initialOf(String name) {
  final t = name.trim();
  return t.isEmpty ? '?' : t.characters.first.toUpperCase();
}

void showGroupsError(BuildContext context, Object error) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(
  SnackBar(content: Text(error is GroupsRepositoryException ? error.message : 'Something went wrong. Try again.')),
);

String _day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String _moment(DateTime d) => '${_day(d)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

class GroupsExperience extends StatefulWidget {
  const GroupsExperience({super.key, required this.repository, this.session, this.translate});
  final GroupTranslator? translate;
  final GroupsRepository repository;
  final ValueListenable<NomadSession?>? session;
  @override
  State<GroupsExperience> createState() => _GroupsExperienceState();
}

class _GroupsExperienceState extends State<GroupsExperience> {
  late final _offline = ValueNotifier<NomadSession?>(
    const NomadSession(userId: 'offline', displayName: 'Traveller', offline: true),
  );
  ValueListenable<NomadSession?> get session => widget.session ?? _offline;

  @override
  void initState() {
    super.initState();
    GroupLinks.openChat.addListener(_linkedChat);
    WidgetsBinding.instance.addPostFrameCallback((_) => _linkedChat());
  }

  @override
  void dispose() {
    GroupLinks.openChat.removeListener(_linkedChat);
    _offline.dispose();
    super.dispose();
  }

  /// Opens the chat a tapped notification points at (after a sync, so the
  /// new message is there).
  Future<void> _linkedChat() async {
    final id = GroupLinks.openChat.value;
    if (id == null || !mounted) return;
    GroupLinks.openChat.value = null;
    await widget.repository.syncNow().timeout(const Duration(seconds: 8), onTimeout: () {});
    final group = await widget.repository.groupById(id);
    if (group == null || !mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    _push(
      context,
      GroupChatPage(repository: widget.repository, group: group, session: session.value, translate: widget.translate),
    );
  }

  void _push(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<NomadSession?>(
    valueListenable: session,
    builder: (context, current, _) {
      final userId = current?.userId ?? 'offline';
      return DefaultTabController(
        length: 3,
        child: Material(
          color: context.nomadColors.surfaceGround,
          child: NestedScrollView(
            headerSliverBuilder: (context, _) => [
              NomadSliverAppBar(
                kicker: 'GUIDES & TRAVEL GROUPS',
                title: 'Groups',
                // NomadAppBar allows at most two actions. "Create a group" lives
                // in the My groups tab, so the bar holds notifications and, for
                // admins, guide administration.
                actions: [
                  NomadAppBarAction(
                    icon: NomadGlyphs.message,
                    label: 'Notifications',
                    onPressed: () =>
                        _push(context, GroupNotificationsPage(repository: widget.repository, userId: userId)),
                  ),
                  if (current?.isAdmin == true)
                    NomadAppBarAction(
                      icon: NomadGlyphs.check,
                      label: 'Guide administration',
                      onPressed: () => _push(context, GuideAdminPage(repository: widget.repository, session: current)),
                    ),
                ],
              ),
              SliverPersistentHeader(pinned: true, delegate: _TabsDelegate(context.nomadColors.surfaceGround)),
            ],
            body: TabBarView(
              children: [
                GroupsList(
                  key: ValueKey('groups-$userId'),
                  repository: widget.repository,
                  session: current,
                  onOpen: (g) => _open(context, g, current),
                  onCreate: () => _create(context, current),
                ),
                GuidesList(key: ValueKey('guides-$userId'), repository: widget.repository, session: current),
                GroupsMapPage(
                  key: ValueKey('map-$userId'),
                  repository: widget.repository,
                  session: current,
                  embedded: true,
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Future<void> _create(BuildContext context, NomadSession? current) async {
    final draft = await showModalBottomSheet<GroupDraft>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const GroupForm(),
    );
    if (draft == null) return;
    try {
      final group = await widget.repository.createGroup(
        ownerId: current?.userId ?? 'offline',
        ownerName: current?.displayName ?? 'Traveller',
        name: draft.name,
        description: draft.description,
        destination: draft.destination,
        maxMembers: draft.maxMembers,
        visibility: draft.visibility,
      );
      if (context.mounted) _open(context, group, current);
    } catch (e) {
      if (context.mounted) showGroupsError(context, e);
    }
  }

  void _open(BuildContext context, TravelGroup group, NomadSession? current) => _push(
    context,
    GroupDetailPage(repository: widget.repository, group: group, session: current, translate: widget.translate),
  );
}

class _TabsDelegate extends SliverPersistentHeaderDelegate {
  const _TabsDelegate(this.color);
  final Color color;
  @override
  double get minExtent => 52;
  @override
  double get maxExtent => 52;
  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => Material(
    color: color,
    child: const SizedBox(
      height: 52,
      child: TabBar(
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        tabs: [
          Tab(text: 'My groups'),
          Tab(text: 'Guides'),
          Tab(text: 'Map'),
        ],
      ),
    ),
  );
  @override
  bool shouldRebuild(_TabsDelegate oldDelegate) => oldDelegate.color != color;
}

class GroupsList extends StatefulWidget {
  const GroupsList({
    super.key,
    required this.repository,
    required this.session,
    required this.onOpen,
    required this.onCreate,
  });
  final GroupsRepository repository;
  final NomadSession? session;
  final ValueChanged<TravelGroup> onOpen;
  final VoidCallback onCreate;
  @override
  State<GroupsList> createState() => _GroupsListState();
}

class _GroupsListState extends State<GroupsList> {
  List<TravelGroup>? groups;
  Object? error;
  String query = '';
  String get userId => widget.session?.userId ?? 'offline';

  @override
  void initState() {
    super.initState();
    widget.repository.addListener(load);
    load();
  }

  @override
  void dispose() {
    widget.repository.removeListener(load);
    super.dispose();
  }

  Future<void> load() async {
    try {
      final value = await widget.repository.groupsFor(userId);
      if (mounted) {
        setState(() {
          groups = value;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  void _scan() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => GroupInvitationScannerPage(
        repository: widget.repository,
        userId: userId,
        displayName: widget.session?.displayName ?? 'Traveller',
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final margin = NomadLayout.of(context).screenMargin;
    final all = groups;
    final shown = (all ?? const <TravelGroup>[])
        .where((g) => '${g.name} ${g.destination}'.toLowerCase().contains(query.toLowerCase()))
        .toList();
    return RefreshIndicator(
      onRefresh: load,
      child: ListView(
        padding: EdgeInsets.fromLTRB(margin, 16, margin, 120),
        children: [
          NomadTextField(
            label: 'Search groups',
            hint: 'Destination or group name',
            onChanged: (v) => setState(() => query = v),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              NomadButton.secondary(label: 'Join with code', compact: true, onPressed: _scan),
              NomadButton.secondary(label: 'Create a group', compact: true, onPressed: widget.onCreate),
            ],
          ),
          const SizedBox(height: 14),
          if (error != null)
            NomadErrorCard(message: 'Groups could not be loaded.', actionLabel: 'Retry', onAction: load)
          else if (all == null)
            const NomadSkeleton(lines: 3)
          else if (shown.isEmpty)
            NomadEmptyState(
              title: all.isEmpty ? 'No groups yet' : 'No match',
              message: all.isEmpty
                  ? 'Create a group for your next journey, join a public group, or scan an invitation.'
                  : 'No group matches this search.',
            )
          else
            for (final group in shown)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: GroupCard(group: group, onTap: () => widget.onOpen(group)),
              ),
        ],
      ),
    );
  }
}

class GroupCard extends StatelessWidget {
  const GroupCard({super.key, required this.group, required this.onTap});
  final TravelGroup group;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(NomadRadiusTokens.card),
        child: NomadCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: NomadText(group.name, spec: NomadTypeTokens.titleM, maxLines: 2)),
                  NomadPill(group.visibility == GroupVisibility.public ? 'Public' : 'Private'),
                ],
              ),
              if (group.destination.isNotEmpty) ...[
                const SizedBox(height: 8),
                NomadText(group.destination, spec: NomadTypeTokens.bodyM, color: context.nomadColors.inkSecondary),
              ],
              if (group.description.isNotEmpty) ...[
                const SizedBox(height: 6),
                NomadText(
                  group.description,
                  spec: NomadTypeTokens.bodyS,
                  color: context.nomadColors.inkSecondary,
                  maxLines: 2,
                ),
              ],
              const SizedBox(height: 12),
              NomadText(
                'Up to ${group.maxMembers} travellers',
                spec: NomadTypeTokens.bodyS,
                color: context.nomadColors.inkTertiary,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

// Guides ---------------------------------------------------------------------

class GuidesList extends StatefulWidget {
  const GuidesList({super.key, required this.repository, required this.session});
  final GroupsRepository repository;
  final NomadSession? session;
  @override
  State<GuidesList> createState() => _GuidesListState();
}

class _GuidesListState extends State<GuidesList> {
  String query = '';
  List<Guide>? guides;
  Object? error;
  final Set<String> _saved = {};

  /// "Saved guides": only the ones this person kept.
  bool savedOnly = false;
  String get userId => widget.session?.userId ?? 'offline';

  @override
  void initState() {
    super.initState();
    widget.repository.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    widget.repository.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final all = await widget.repository.verifiedGuides();
      final saved = await widget.repository.savedGuides(userId);
      if (!mounted) return;
      setState(() {
        guides = all;
        error = null;
        _saved
          ..clear()
          ..addAll(saved.map((s) => s.guideId));
      });
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  List<Guide> get _shown {
    final all = [
      for (final g in guides ?? const <Guide>[])
        if (!savedOnly || _saved.contains(g.id)) g,
    ];
    final q = query.trim();
    if (q.isEmpty) return all;
    // Best matches first, among verified guides only (the service enforces it too).
    final ranked = GuideRecommendationService().recommend(all, freeText: q, destination: q);
    final lower = q.toLowerCase();
    return [
      for (final g in ranked)
        if ('${g.name} ${g.destination} ${g.specialties.join(' ')} ${g.languages.join(' ')}'.toLowerCase().contains(
          lower,
        ))
          g,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final margin = NomadLayout.of(context).screenMargin;
    final shown = _shown;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: EdgeInsets.fromLTRB(margin, 16, margin, 120),
        children: [
          NomadTextField(
            label: 'Search guides',
            hint: 'Destination, language or interest',
            onChanged: (v) => setState(() => query = v),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              NomadButton.secondary(
                label: 'My guide requests',
                compact: true,
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => GuideRequestsPage(repository: widget.repository, session: widget.session),
                  ),
                ),
              ),
              // The guides kept with the bookmark on a card; tap again for all of them.
              Semantics(
                selected: savedOnly,
                child: savedOnly
                    ? NomadButton(
                        label: 'Saved guides (${_saved.length}) · show all',
                        compact: true,
                        onPressed: () => setState(() => savedOnly = false),
                      )
                    : NomadButton.secondary(
                        label: 'Saved guides (${_saved.length})',
                        compact: true,
                        onPressed: () => setState(() => savedOnly = true),
                      ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const NomadNotice(
            'Only guides an administrator has verified, with a stated source, are listed. Available offline: the catalogue is stored on this phone. NOMAD never invents ratings, qualifications or availability.',
          ),
          const SizedBox(height: 12),
          if (error != null)
            NomadErrorCard(message: 'The guide catalogue could not be loaded.', actionLabel: 'Retry', onAction: _load)
          else if (guides == null)
            const NomadSkeleton(lines: 3)
          else if (shown.isEmpty)
            NomadEmptyState(
              title: guides!.isEmpty
                  ? 'No verified guides yet'
                  : savedOnly && _saved.isEmpty
                  ? 'No saved guides yet'
                  : 'No match',
              message: guides!.isEmpty
                  ? 'Guides appear here once an administrator adds and verifies them.'
                  : savedOnly && _saved.isEmpty
                  ? 'Tap the bookmark on a guide to keep it here.'
                  : savedOnly
                  ? 'None of your saved guides matches this search.'
                  : 'No verified guide matches this search.',
            ),
          for (final guide in shown)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: GuideCard(
                guide: guide,
                saved: _saved.contains(guide.id),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        GuideDetailPage(guide: guide, repository: widget.repository, session: widget.session),
                  ),
                ),
                onSave: () async {
                  try {
                    if (_saved.contains(guide.id)) {
                      await widget.repository.unsaveGuide(userId, guide.id);
                    } else {
                      await widget.repository.saveGuide(userId, guide.id);
                    }
                  } catch (e) {
                    if (context.mounted) showGroupsError(context, e);
                  }
                },
              ),
            ),
        ],
      ),
    );
  }
}

class GuideCard extends StatelessWidget {
  const GuideCard({super.key, required this.guide, required this.onTap, required this.saved, required this.onSave});
  final Guide guide;
  final VoidCallback onTap;
  final bool saved;
  final VoidCallback onSave;
  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(NomadRadiusTokens.card),
      child: NomadCard(
        child: Row(
          children: [
            CircleAvatar(child: Text(initialOf(guide.name))),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(child: NomadText(guide.name, spec: NomadTypeTokens.titleM, maxLines: 1)),
                      const SizedBox(width: 6),
                      const NomadPill('Verified', strong: true),
                    ],
                  ),
                  NomadText(
                    [guide.destination, if (guide.specialties.isNotEmpty) guide.specialties.first].join(' · '),
                    spec: NomadTypeTokens.bodyS,
                    color: context.nomadColors.inkSecondary,
                  ),
                  if (guide.bio.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    NomadText(guide.bio, spec: NomadTypeTokens.bodyS, maxLines: 2),
                  ],
                ],
              ),
            ),
            IconButton(
              onPressed: onSave,
              tooltip: saved ? 'Remove saved guide' : 'Save guide',
              icon: Icon(saved ? Icons.bookmark : Icons.bookmark_border),
            ),
          ],
        ),
      ),
    ),
  );
}

class GuideDetailPage extends StatefulWidget {
  const GuideDetailPage({super.key, required this.guide, required this.repository, required this.session});
  final Guide guide;
  final GroupsRepository repository;
  final NomadSession? session;
  @override
  State<GuideDetailPage> createState() => _GuideDetailPageState();
}

class _GuideDetailPageState extends State<GuideDetailPage> {
  late Future<List<GuideFeedback>> _reviews = widget.repository.guideFeedback(widget.guide.id);

  @override
  Widget build(BuildContext context) {
    final guide = widget.guide;
    final c = context.nomadColors;
    String orNot(String v) => v.trim().isEmpty ? 'Not provided' : v.trim();
    return Scaffold(
      backgroundColor: c.surfaceGround,
      body: CustomScrollView(
        slivers: [
          NomadSliverAppBar(kicker: 'LOCAL GUIDE · VERIFIED', title: guide.name, onBack: () => Navigator.pop(context)),
          SliverPadding(
            padding: EdgeInsets.all(NomadLayout.of(context).screenMargin),
            sliver: SliverList.list(
              children: [
                if (guide.bio.isNotEmpty) NomadText(guide.bio, spec: NomadTypeTokens.bodyM),
                NomadSection(
                  title: 'Profile',
                  children: [
                    NomadLinkRow(title: 'Destination', value: orNot(guide.destination)),
                    NomadLinkRow(title: 'Languages', value: orNot(guide.languages.join(', '))),
                    NomadLinkRow(title: 'Specialties', value: orNot(guide.specialties.join(', '))),
                    NomadLinkRow(title: 'Qualifications', value: orNot(guide.qualifications.join(', '))),
                    NomadLinkRow(
                      title: 'Experience',
                      value: guide.experienceYears == null ? 'Not provided' : '${guide.experienceYears} years',
                    ),
                    NomadLinkRow(title: 'Availability', value: orNot(guide.availability)),
                    NomadLinkRow(title: 'Accessibility', value: orNot(guide.accessibilityInformation)),
                    NomadLinkRow(title: 'Travel styles', value: orNot(guide.travelStyles.join(', '))),
                    NomadLinkRow(title: 'Source', value: orNot(guide.dataSource)),
                  ],
                ),
                NomadSection(
                  title: 'Reviews',
                  children: [
                    FutureBuilder<List<GuideFeedback>>(
                      future: _reviews,
                      builder: (context, snap) {
                        if (snap.hasError) {
                          return NomadErrorCard(
                            message: 'Reviews could not be loaded.',
                            actionLabel: 'Retry',
                            onAction: () => setState(() {
                              _reviews = widget.repository.guideFeedback(guide.id);
                            }),
                          );
                        }
                        final reviews = snap.data;
                        if (reviews == null) return const NomadSkeleton(lines: 2);
                        if (reviews.isEmpty) {
                          return NomadText(
                            'No published reviews yet.',
                            spec: NomadTypeTokens.bodyS,
                            color: c.inkTertiary,
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final r in reviews)
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 6),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    NomadText(r.category, spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
                                    NomadText(r.review, spec: NomadTypeTokens.bodyM),
                                    NomadText(_day(r.createdAt), spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
                                  ],
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const NomadNotice('Guide requests are enquiries only. No payment or checkout happens in NOMAD.'),
                const SizedBox(height: 16),
                NomadButton(label: 'Request this guide', onPressed: () => _request(context)),
                const SizedBox(height: 40),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _request(BuildContext context) async {
    final form = await showDialog<GuideRequestDraft>(context: context, builder: (_) => const GuideRequestDialog());
    if (form == null) return;
    try {
      await widget.repository.createGuideRequest(
        guideId: widget.guide.id,
        requesterId: widget.session?.userId ?? 'offline',
        destination: widget.guide.destination,
        startsAt: form.startsAt,
        groupSize: form.groupSize,
        requirements: form.requirements,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Request sent. Follow it in Guides → My guide requests.')));
      }
    } catch (error) {
      if (context.mounted) showGroupsError(context, error);
    }
  }
}

/// The traveller's guide requests: status, edit, cancel, answer a proposed
/// time, and review a completed one.
class GuideRequestsPage extends StatefulWidget {
  const GuideRequestsPage({super.key, required this.repository, required this.session});
  final GroupsRepository repository;
  final NomadSession? session;
  @override
  State<GuideRequestsPage> createState() => _GuideRequestsPageState();
}

class _GuideRequestsPageState extends State<GuideRequestsPage> {
  String get userId => widget.session?.userId ?? 'offline';
  late Future<(List<GuideRequest>, Map<String, String>)> _data = _fetch();

  Future<(List<GuideRequest>, Map<String, String>)> _fetch() async {
    final requests = await widget.repository.guideRequests(userId);
    final names = {for (final g in await widget.repository.guideCatalogue()) g.id: g.name};
    return (requests, names);
  }

  void _reload() => setState(() {
    _data = _fetch();
  });

  Future<void> _act(Future<void> Function() action, String done) async {
    try {
      await action();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
      _reload();
    } catch (e) {
      if (mounted) showGroupsError(context, e);
    }
  }

  static String statusLabel(GuideRequestStatus s) => switch (s) {
    GuideRequestStatus.pending => 'Waiting for an answer',
    GuideRequestStatus.accepted => 'Accepted',
    GuideRequestStatus.rejected => 'Declined',
    GuideRequestStatus.proposed => 'Another time proposed',
    GuideRequestStatus.alternativeAccepted => 'New time accepted',
    GuideRequestStatus.alternativeDeclined => 'New time declined',
    GuideRequestStatus.cancelled => 'Cancelled',
    GuideRequestStatus.completed => 'Completed',
  };

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Scaffold(
      backgroundColor: c.surfaceGround,
      body: FutureBuilder<(List<GuideRequest>, Map<String, String>)>(
        future: _data,
        builder: (context, snap) {
          final data = snap.data;
          final children = <Widget>[
            if (snap.hasError)
              NomadErrorCard(message: 'Requests could not be loaded.', actionLabel: 'Retry', onAction: _reload),
            if (data == null && !snap.hasError) const NomadSkeleton(lines: 3),
            if (data != null && data.$1.isEmpty)
              const NomadEmptyState(title: 'No requests yet', message: 'Open a verified guide to send an enquiry.'),
            if (data != null)
              for (final r in data.$1)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: NomadCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        NomadText(data.$2[r.guideId] ?? 'Guide no longer listed', spec: NomadTypeTokens.titleM),
                        const SizedBox(height: 4),
                        NomadPill(statusLabel(r.status), strong: r.status == GuideRequestStatus.proposed),
                        const SizedBox(height: 6),
                        NomadText(
                          '${_moment(r.startsAt)} · ${r.groupSize} ${r.groupSize == 1 ? 'person' : 'people'} · ${r.destination}',
                          spec: NomadTypeTokens.bodyS,
                          color: c.inkSecondary,
                        ),
                        if (r.requirements.isNotEmpty) NomadText(r.requirements, spec: NomadTypeTokens.bodyS),
                        if (r.decisionMessage.isNotEmpty)
                          NomadText('Reply: ${r.decisionMessage}', spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                        if (r.status == GuideRequestStatus.proposed && r.proposedAt != null)
                          NomadText('Proposed time: ${_moment(r.proposedAt!)}', spec: NomadTypeTokens.bodyS),
                        NomadText('Sent ${_moment(r.createdAt)}', spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (r.status == GuideRequestStatus.pending) ...[
                              NomadButton.secondary(label: 'Edit', compact: true, onPressed: () => _edit(r)),
                              NomadButton.secondary(
                                label: 'Cancel request',
                                compact: true,
                                onPressed: () => _act(
                                  () => widget.repository.cancelGuideRequest(r.id, requesterId: userId),
                                  'Request cancelled.',
                                ),
                              ),
                            ],
                            if (r.status == GuideRequestStatus.proposed) ...[
                              NomadButton(
                                label: 'Accept new time',
                                compact: true,
                                onPressed: () => _act(
                                  () =>
                                      widget.repository.respondToGuideProposal(r.id, requesterId: userId, accept: true),
                                  'New time accepted.',
                                ),
                              ),
                              NomadButton.secondary(
                                label: 'Decline',
                                compact: true,
                                onPressed: () => _act(
                                  () => widget.repository.respondToGuideProposal(
                                    r.id,
                                    requesterId: userId,
                                    accept: false,
                                  ),
                                  'Proposal declined.',
                                ),
                              ),
                            ],
                            if (r.status == GuideRequestStatus.completed)
                              NomadButton.secondary(
                                label: 'Write a review',
                                compact: true,
                                onPressed: () => _review(r),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
          ];
          return CustomScrollView(
            slivers: [
              NomadSliverAppBar(
                kicker: 'GUIDES',
                title: 'My guide requests',
                onBack: () => Navigator.of(context).maybePop(),
              ),
              SliverPadding(
                padding: EdgeInsets.all(NomadLayout.of(context).screenMargin),
                sliver: SliverList.list(children: children),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _edit(GuideRequest r) async {
    final form = await showDialog<GuideRequestDraft>(
      context: context,
      builder: (_) => GuideRequestDialog(initial: r),
    );
    if (form == null) return;
    await _act(
      () => widget.repository.updateGuideRequest(
        r.id,
        requesterId: userId,
        startsAt: form.startsAt,
        groupSize: form.groupSize,
        requirements: form.requirements,
      ),
      'Request updated.',
    );
  }

  Future<void> _review(GuideRequest r) async {
    final text = TextEditingController();
    var category = 'Overall';
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialog) => AlertDialog(
          title: const Text('Review this guide'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButton<String>(
                  value: category,
                  isExpanded: true,
                  items: [
                    for (final v in const ['Overall', 'Knowledge', 'Communication', 'Accessibility', 'Punctuality'])
                      DropdownMenuItem(value: v, child: Text(v)),
                  ],
                  onChanged: (v) => setDialog(() => category = v ?? category),
                ),
                TextField(
                  controller: text,
                  maxLines: 4,
                  decoration: const InputDecoration(labelText: 'Your review'),
                ),
                const SizedBox(height: 8),
                const Text('An administrator checks reviews before they are published.'),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Send')),
          ],
        ),
      ),
    );
    final review = text.text;
    text.dispose();
    if (ok != true) return;
    await _act(
      () => widget.repository.addGuideFeedback(
        GuideFeedback(
          id: 'feedback-${DateTime.now().microsecondsSinceEpoch}',
          guideId: r.guideId,
          requestId: r.id,
          userId: userId,
          category: category,
          review: review,
          relevant: true,
          createdAt: DateTime.now(),
        ),
      ),
      'Review sent for moderation.',
    );
  }
}

// Administration -------------------------------------------------------------

class GuideAdminPage extends StatefulWidget {
  const GuideAdminPage({super.key, required this.repository, required this.session});
  final GroupsRepository repository;
  final NomadSession? session;
  @override
  State<GuideAdminPage> createState() => _GuideAdminPageState();
}

enum _AdminView { guides, requests, reviews }

class _GuideAdminPageState extends State<GuideAdminPage> {
  String query = '';
  _AdminView view = _AdminView.guides;
  int _version = 0;

  UserRole get role => widget.session?.role ?? UserRole.traveller;
  String get actorId => widget.session?.userId ?? 'admin';

  Future<void> _act(Future<void> Function() action, String done) async {
    try {
      await action();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
    } catch (e) {
      if (mounted) showGroupsError(context, e);
    }
    if (mounted) setState(() => _version++);
  }

  Future<String?> _reason(String title) async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: reason,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'Reason or note'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Confirm')),
        ],
      ),
    );
    final value = reason.text.trim();
    reason.dispose();
    return ok == true ? value : null;
  }

  @override
  Widget build(BuildContext context) {
    final margin = NomadLayout.of(context).screenMargin;
    if (role != UserRole.admin) {
      return Scaffold(
        backgroundColor: context.nomadColors.surfaceGround,
        appBar: AppBar(title: const Text('Guide administration')),
        body: const Padding(
          padding: EdgeInsets.all(24),
          child: NomadNotice('Only administrators can manage the guide catalogue.', problem: true),
        ),
      );
    }
    return Scaffold(
      backgroundColor: context.nomadColors.surfaceGround,
      // Bottom corners belong to the shell (Kit tag left, Uncle Iroh right).
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: view == _AdminView.guides
          ? FloatingActionButton.extended(
              onPressed: _createGuide,
              icon: const Icon(Icons.add),
              label: const Text('Add guide'),
            )
          : null,
      body: CustomScrollView(
        slivers: [
          NomadSliverAppBar(kicker: 'ADMINISTRATION', title: 'Guides', onBack: () => Navigator.of(context).maybePop()),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(margin, 8, margin, 120),
            sliver: SliverList.list(
              children: [
                NomadChoiceRow<_AdminView>(
                  value: view,
                  options: const [
                    (_AdminView.guides, 'Catalogue'),
                    (_AdminView.requests, 'Requests'),
                    (_AdminView.reviews, 'Reviews'),
                  ],
                  onChanged: (v) => setState(() => view = v),
                ),
                const SizedBox(height: 16),
                KeyedSubtree(
                  key: ValueKey('$view-$_version'),
                  child: switch (view) {
                    _AdminView.guides => _guides(),
                    _AdminView.requests => _requests(),
                    _AdminView.reviews => _reviews(),
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _guides() => FutureBuilder<List<Guide>>(
    future: widget.repository.guideCatalogue(query: query),
    builder: (context, snapshot) {
      final guides = snapshot.data;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NomadTextField(
            label: 'Search records',
            hint: 'Name or destination',
            onChanged: (value) => setState(() => query = value),
          ),
          const SizedBox(height: 12),
          if (snapshot.hasError)
            NomadErrorCard(
              message: 'Catalogue unavailable.',
              actionLabel: 'Retry',
              onAction: () => setState(() => _version++),
            ),
          if (guides == null && !snapshot.hasError) const NomadSkeleton(lines: 3),
          if (guides != null && guides.isEmpty)
            const NomadEmptyState(
              title: 'No guide records',
              message: 'Add a guide with a source you can stand behind. Nothing is invented.',
            ),
          if (guides != null)
            for (final guide in guides)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: NomadCard(
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(guide.name),
                    subtitle: Text(
                      '${guide.destination} · ${guide.verificationStatus.name}${guide.active ? '' : ' · inactive'}\nSource: ${guide.dataSource}',
                    ),
                    isThreeLine: true,
                    trailing: PopupMenuButton<GuideVerificationStatus>(
                      tooltip: 'Change status',
                      onSelected: (status) async {
                        final reason = await _reason('Mark as ${status.name}');
                        if (reason == null) return;
                        await _act(
                          () => widget.repository.setGuideStatus(
                            guide.id,
                            status,
                            actorRole: role,
                            actorId: actorId,
                            reason: reason,
                          ),
                          'Status changed to ${status.name}.',
                        );
                      },
                      itemBuilder: (_) => [
                        for (final status in GuideVerificationStatus.values)
                          if (status != guide.verificationStatus)
                            PopupMenuItem(value: status, child: Text('Mark ${status.name}')),
                      ],
                    ),
                  ),
                ),
              ),
        ],
      );
    },
  );

  Widget _requests() => FutureBuilder<List<GuideRequest>>(
    future: widget.repository.allGuideRequests(actorRole: role),
    builder: (context, snapshot) {
      final rows = snapshot.data;
      final c = context.nomadColors;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const NomadNotice(
            'Guides are catalogue records, not accounts: answer their requests here after contacting them.',
          ),
          const SizedBox(height: 12),
          if (snapshot.hasError)
            NomadErrorCard(
              message: 'Requests unavailable.',
              actionLabel: 'Retry',
              onAction: () => setState(() => _version++),
            ),
          if (rows == null && !snapshot.hasError) const NomadSkeleton(lines: 3),
          if (rows != null && rows.isEmpty)
            const NomadEmptyState(title: 'No requests', message: 'Guide enquiries from travellers appear here.'),
          if (rows != null)
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: NomadCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NomadText('${r.destination} · ${_moment(r.startsAt)}', spec: NomadTypeTokens.titleM),
                      NomadText(
                        '${_GuideRequestsPageState.statusLabel(r.status)} · ${r.groupSize} people',
                        spec: NomadTypeTokens.bodyS,
                        color: c.inkSecondary,
                      ),
                      if (r.requirements.isNotEmpty) NomadText(r.requirements, spec: NomadTypeTokens.bodyS),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (r.status == GuideRequestStatus.pending) ...[
                            NomadButton(
                              label: 'Accept',
                              compact: true,
                              onPressed: () => _process(r, GuideRequestStatus.accepted),
                            ),
                            NomadButton.secondary(
                              label: 'Decline',
                              compact: true,
                              onPressed: () => _process(r, GuideRequestStatus.rejected),
                            ),
                            NomadButton.secondary(label: 'Propose time', compact: true, onPressed: () => _propose(r)),
                          ],
                          if (r.status == GuideRequestStatus.accepted ||
                              r.status == GuideRequestStatus.alternativeAccepted)
                            NomadButton.secondary(
                              label: 'Mark completed',
                              compact: true,
                              onPressed: () => _act(
                                () =>
                                    widget.repository.completeGuideRequest(r.id, actorId: actorId, administrator: true),
                                'Marked as completed.',
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
        ],
      );
    },
  );

  Future<void> _process(GuideRequest r, GuideRequestStatus status) async {
    final note = await _reason(status == GuideRequestStatus.accepted ? 'Accept request' : 'Decline request');
    if (note == null) return;
    await _act(
      () => widget.repository.processGuideRequest(
        r.id,
        actorId: actorId,
        status: status,
        message: note,
        administrator: true,
      ),
      'Request updated.',
    );
  }

  Future<void> _propose(GuideRequest r) async {
    final date = await showDatePicker(
      context: context,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      initialDate: r.startsAt.isAfter(DateTime.now()) ? r.startsAt : DateTime.now().add(const Duration(days: 1)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(r.startsAt));
    if (time == null || !mounted) return;
    final note = await _reason('Propose another time');
    if (note == null) return;
    await _act(
      () => widget.repository.processGuideRequest(
        r.id,
        actorId: actorId,
        status: GuideRequestStatus.proposed,
        message: note,
        alternativeAt: DateTime(date.year, date.month, date.day, time.hour, time.minute),
        administrator: true,
      ),
      'Alternative time proposed.',
    );
  }

  Widget _reviews() => FutureBuilder<List<GuideFeedback>>(
    future: widget.repository.pendingGuideFeedback(actorRole: role),
    builder: (context, snapshot) {
      final rows = snapshot.data;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (snapshot.hasError)
            NomadErrorCard(
              message: 'Reviews unavailable.',
              actionLabel: 'Retry',
              onAction: () => setState(() => _version++),
            ),
          if (rows == null && !snapshot.hasError) const NomadSkeleton(lines: 3),
          if (rows != null && rows.isEmpty)
            const NomadEmptyState(
              title: 'Nothing to moderate',
              message: 'New guide reviews wait here before they are published.',
            ),
          if (rows != null)
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: NomadCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NomadText(r.category, spec: NomadTypeTokens.labelMicro, color: context.nomadColors.inkTertiary),
                      NomadText(r.review, spec: NomadTypeTokens.bodyM),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          NomadButton(
                            label: 'Publish',
                            compact: true,
                            onPressed: () => _moderate(r, GuideReviewStatus.published),
                          ),
                          NomadButton.secondary(
                            label: 'Reject',
                            compact: true,
                            onPressed: () => _moderate(r, GuideReviewStatus.rejected),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
        ],
      );
    },
  );

  Future<void> _moderate(GuideFeedback r, GuideReviewStatus status) async {
    final reason = await _reason(status == GuideReviewStatus.published ? 'Publish review' : 'Reject review');
    if (reason == null) return;
    await _act(
      () => widget.repository.moderateGuideFeedback(
        r.id,
        moderatorId: actorId,
        status: status,
        reason: reason,
        actorRole: role,
      ),
      'Review ${status.name}.',
    );
  }

  Future<void> _createGuide() async {
    final guide = await showModalBottomSheet<Guide>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _GuideForm(),
    );
    if (guide == null) return;
    await _act(
      () => widget.repository.createGuide(guide, actorRole: role, actorId: actorId).then((_) {}),
      'Guide added as pending. Verify it once the evidence is reviewed.',
    );
  }
}

class _GuideForm extends StatefulWidget {
  const _GuideForm();
  @override
  State<_GuideForm> createState() => _GuideFormState();
}

class _GuideFormState extends State<_GuideForm> {
  final name = TextEditingController(),
      bio = TextEditingController(),
      destination = TextEditingController(),
      languages = TextEditingController(),
      specialties = TextEditingController(),
      qualifications = TextEditingController(),
      availability = TextEditingController(),
      experience = TextEditingController(),
      accessibility = TextEditingController(),
      styles = TextEditingController(),
      source = TextEditingController();
  String? problem;

  List<TextEditingController> get _all => [
    name,
    bio,
    destination,
    languages,
    specialties,
    qualifications,
    availability,
    experience,
    accessibility,
    styles,
    source,
  ];

  @override
  void dispose() {
    for (final c in _all) {
      c.dispose();
    }
    super.dispose();
  }

  static List<String> _list(TextEditingController c) => [
    for (final v in c.text.split(','))
      if (v.trim().isNotEmpty) v.trim().replaceAll('|', '/'),
  ];

  @override
  Widget build(BuildContext context) => GroupsSheet(
    title: 'Add a guide record',
    children: [
      const NomadNotice(
        'Enter only what you can verify. Leave a field empty rather than guessing; it shows as “Not provided”.',
      ),
      const SizedBox(height: 12),
      NomadTextField(label: 'Name', controller: name),
      const SizedBox(height: 10),
      NomadTextField(label: 'Destination', controller: destination),
      const SizedBox(height: 10),
      NomadTextField(label: 'About (optional)', controller: bio, minLines: 2, maxLines: 4),
      const SizedBox(height: 10),
      NomadTextField(label: 'Languages (comma separated)', controller: languages),
      const SizedBox(height: 10),
      NomadTextField(label: 'Specialties (comma separated)', controller: specialties),
      const SizedBox(height: 10),
      NomadTextField(label: 'Qualifications (comma separated)', controller: qualifications),
      const SizedBox(height: 10),
      NomadTextField(
        label: 'Years of experience (optional)',
        controller: experience,
        keyboardType: TextInputType.number,
      ),
      const SizedBox(height: 10),
      NomadTextField(label: 'Availability (optional)', controller: availability),
      const SizedBox(height: 10),
      NomadTextField(label: 'Accessibility details (optional)', controller: accessibility),
      const SizedBox(height: 10),
      NomadTextField(label: 'Travel styles (comma separated)', controller: styles),
      const SizedBox(height: 10),
      NomadTextField(label: 'Data source (required)', hint: 'Where this information was checked', controller: source),
      if (problem != null) ...[const SizedBox(height: 10), NomadNotice(problem!, problem: true)],
      const SizedBox(height: 16),
      NomadButton(
        label: 'Save as pending',
        expand: true,
        onPressed: () {
          final years = experience.text.trim().isEmpty ? null : int.tryParse(experience.text.trim());
          if (name.text.trim().length < 2 || destination.text.trim().isEmpty || source.text.trim().isEmpty) {
            return setState(() => problem = 'Name, destination and data source are required.');
          }
          if (experience.text.trim().isNotEmpty && years == null) {
            return setState(() => problem = 'Experience must be a whole number of years.');
          }
          Navigator.pop(
            context,
            Guide(
              id: 'guide-${DateTime.now().microsecondsSinceEpoch}',
              name: name.text.trim(),
              bio: bio.text.trim(),
              destination: destination.text.trim(),
              languages: _list(languages),
              specialties: _list(specialties),
              availability: availability.text.trim(),
              verified: false,
              createdAt: DateTime.now(),
              experienceYears: years,
              qualifications: _list(qualifications),
              travelStyles: _list(styles),
              accessibilityInformation: accessibility.text.trim(),
              dataSource: source.text.trim(),
            ),
          );
        },
      ),
    ],
  );
}

// Notifications --------------------------------------------------------------

class GroupNotificationsPage extends StatefulWidget {
  const GroupNotificationsPage({super.key, required this.repository, required this.userId});
  final GroupsRepository repository;
  final String userId;
  @override
  State<GroupNotificationsPage> createState() => _GroupNotificationsPageState();
}

class _GroupNotificationsPageState extends State<GroupNotificationsPage> {
  late Future<List<GroupNotification>> _rows = widget.repository.notifications(widget.userId);

  void _reload() => setState(() {
    _rows = widget.repository.notifications(widget.userId);
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.nomadColors.surfaceGround,
    body: FutureBuilder<List<GroupNotification>>(
      future: _rows,
      builder: (context, snapshot) {
        final rows = snapshot.data;
        final children = <Widget>[
          if (snapshot.hasError)
            NomadErrorCard(message: 'Notifications unavailable.', actionLabel: 'Retry', onAction: _reload),
          if (rows == null && !snapshot.hasError) const NomadSkeleton(lines: 3),
          if (rows != null && rows.isEmpty)
            const NomadEmptyState(
              title: 'No notifications',
              message: 'Join requests, decisions and new polls appear here.',
            ),
          if (rows != null)
            for (final notification in rows)
              ListTile(
                title: Text(notification.title),
                subtitle: Text('${notification.body}\n${_moment(notification.createdAt)}'),
                isThreeLine: true,
                leading: Icon(notification.read ? Icons.mark_email_read_outlined : Icons.mark_email_unread_outlined),
                onTap: () async {
                  await widget.repository.markNotificationRead(widget.userId, notification.id);
                  _reload();
                },
              ),
        ];
        return CustomScrollView(
          slivers: [
            NomadSliverAppBar(
              kicker: 'GROUPS',
              title: 'Notifications',
              onBack: () => Navigator.of(context).maybePop(),
              actions: [
                NomadAppBarAction(
                  icon: NomadGlyphs.check,
                  label: 'Mark all read',
                  onPressed: () async {
                    await widget.repository.markAllNotificationsRead(widget.userId);
                    _reload();
                  },
                ),
              ],
            ),
            SliverPadding(
              padding: EdgeInsets.all(NomadLayout.of(context).screenMargin),
              sliver: SliverList.list(children: children),
            ),
          ],
        );
      },
    ),
  );
}

// Forms ----------------------------------------------------------------------

class GuideRequestDraft {
  const GuideRequestDraft(this.startsAt, this.groupSize, this.requirements);
  final DateTime startsAt;
  final int groupSize;
  final String requirements;
}

class GuideRequestDialog extends StatefulWidget {
  const GuideRequestDialog({super.key, this.initial});
  final GuideRequest? initial;
  @override
  State<GuideRequestDialog> createState() => _GuideRequestDialogState();
}

class _GuideRequestDialogState extends State<GuideRequestDialog> {
  late DateTime? date = widget.initial?.startsAt;
  late TimeOfDay? time = widget.initial == null ? null : TimeOfDay.fromDateTime(widget.initial!.startsAt);
  late int groupSize = (widget.initial?.groupSize ?? 1).clamp(1, 20).toInt();
  late final requirements = TextEditingController(text: widget.initial?.requirements ?? '');

  @override
  void dispose() {
    requirements.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.initial == null ? 'Request guide' : 'Edit request'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(date == null ? 'Choose date' : _day(date!)),
            trailing: const Icon(Icons.calendar_today),
            onTap: () async {
              final now = DateTime.now();
              final value = await showDatePicker(
                context: context,
                firstDate: DateTime(now.year, now.month, now.day),
                lastDate: now.add(const Duration(days: 365)),
                initialDate: date != null && date!.isAfter(now) ? date! : now.add(const Duration(days: 1)),
              );
              if (value != null) setState(() => date = value);
            },
          ),
          ListTile(
            title: Text(time == null ? 'Choose time' : time!.format(context)),
            trailing: const Icon(Icons.schedule),
            onTap: () async {
              final value = await showTimePicker(
                context: context,
                initialTime: time ?? const TimeOfDay(hour: 10, minute: 0),
              );
              if (value != null) setState(() => time = value);
            },
          ),
          DropdownButtonFormField<int>(
            initialValue: groupSize,
            decoration: const InputDecoration(labelText: 'Group size'),
            items: [for (var i = 1; i <= 20; i++) DropdownMenuItem(value: i, child: Text('$i'))],
            onChanged: (value) => setState(() => groupSize = value ?? 1),
          ),
          TextField(
            controller: requirements,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Requirements (optional)'),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(
        onPressed: date == null || time == null
            ? null
            : () {
                final startsAt = DateTime(date!.year, date!.month, date!.day, time!.hour, time!.minute);
                if (!startsAt.isAfter(DateTime.now())) {
                  ScaffoldMessenger.maybeOf(context)
                      ?.showSnackBar(const SnackBar(content: Text('Choose a time in the future.')));
                  return;
                }
                Navigator.pop(context, GuideRequestDraft(startsAt, groupSize, requirements.text));
              },
        child: Text(widget.initial == null ? 'Send request' : 'Save'),
      ),
    ],
  );
}

class GroupDraft {
  const GroupDraft({
    required this.name,
    required this.description,
    required this.destination,
    required this.maxMembers,
    required this.visibility,
  });
  final String name, description, destination;
  final int maxMembers;
  final GroupVisibility visibility;
}

class GroupForm extends StatefulWidget {
  const GroupForm({super.key, this.initial});
  final TravelGroup? initial;
  @override
  State<GroupForm> createState() => _GroupFormState();
}

class _GroupFormState extends State<GroupForm> {
  late final name = TextEditingController(text: widget.initial?.name ?? ''),
      description = TextEditingController(text: widget.initial?.description ?? ''),
      destination = TextEditingController(text: widget.initial?.destination ?? ''),
      max = TextEditingController(text: '${widget.initial?.maxMembers ?? 20}');
  late GroupVisibility visibility = widget.initial?.visibility ?? GroupVisibility.public;
  String? problem;

  @override
  void dispose() {
    name.dispose();
    description.dispose();
    destination.dispose();
    max.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GroupsSheet(
    title: widget.initial == null ? 'Create a group' : 'Edit group',
    children: [
      NomadTextField(label: 'Group name', controller: name),
      const SizedBox(height: 12),
      NomadTextField(label: 'Destination', controller: destination),
      const SizedBox(height: 12),
      NomadTextField(label: 'Description', controller: description, minLines: 2, maxLines: 4),
      const SizedBox(height: 12),
      NomadTextField(label: 'Maximum members (2–500)', controller: max, keyboardType: TextInputType.number),
      const SizedBox(height: 12),
      NomadChoiceRow<GroupVisibility>(
        value: visibility,
        options: const [(GroupVisibility.public, 'Public'), (GroupVisibility.private, 'Private')],
        onChanged: (v) => setState(() => visibility = v),
      ),
      const SizedBox(height: 6),
      NomadText(
        visibility == GroupVisibility.public
            ? 'Anyone on this phone can find and join it.'
            : 'People join on request (an admin approves) or with an invitation.',
        spec: NomadTypeTokens.bodyS,
        color: context.nomadColors.inkTertiary,
      ),
      if (problem != null) ...[const SizedBox(height: 10), NomadNotice(problem!, problem: true)],
      const SizedBox(height: 16),
      NomadButton(
        label: widget.initial == null ? 'Create group' : 'Save changes',
        expand: true,
        onPressed: () {
          final limit = int.tryParse(max.text.trim());
          if (name.text.trim().length < 2) return setState(() => problem = 'Give your group a name.');
          if (destination.text.trim().isEmpty) return setState(() => problem = 'Add a destination.');
          if (limit == null || limit < 2 || limit > 500)
            return setState(() => problem = 'Member limit must be between 2 and 500.');
          Navigator.pop(
            context,
            GroupDraft(
              name: name.text.trim(),
              description: description.text.trim(),
              destination: destination.text.trim(),
              maxMembers: limit,
              visibility: visibility,
            ),
          );
        },
      ),
    ],
  );
}

class GroupsSheet extends StatelessWidget {
  const GroupsSheet({super.key, required this.title, required this.children});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.viewInsetsOf(context).bottom + 24),
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          NomadText(title, spec: NomadTypeTokens.displayS),
          const SizedBox(height: 18),
          ...children,
        ],
      ),
    ),
  );
}
