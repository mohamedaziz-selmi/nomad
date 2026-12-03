import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:qr/qr.dart';

import 'group_chat.dart';
import 'groups_experience.dart' show GroupDraft, GroupForm, GroupsSheet, initialOf, showGroupsError;
import 'groups_map.dart';

import 'package:latlong2/latlong.dart' show LatLng;

import 'models.dart';
import 'repository.dart';

class GroupDetailPage extends StatefulWidget {
  const GroupDetailPage({
    super.key,
    required this.repository,
    required this.group,
    required this.session,
    this.translate,
  });
  final GroupsRepository repository;
  final TravelGroup group;
  final NomadSession? session;

  /// Translates chat messages; null hides the action.
  final GroupTranslator? translate;
  @override
  State<GroupDetailPage> createState() => _GroupDetailState();
}

class _GroupDetailState extends State<GroupDetailPage> {
  late TravelGroup group = widget.group;
  GroupMember? me;
  List<GroupMember> members = const [];
  List<GroupMember> requests = const [];
  List<MeetingPoint> points = const [];
  List<GroupPoll> polls = const [];
  List<GroupInvitation> invitations = const [];
  GroupMessage? lastMessage;
  int messageCount = 0;
  bool locating = false;
  bool loading = true;
  String? problem;

  String get userId => widget.session?.userId ?? 'offline';
  bool get active => me?.status == MembershipStatus.active;
  bool get manager => active && (me?.role == GroupMemberRole.owner || me?.role == GroupMemberRole.admin);
  bool get owner => group.ownerId == userId;

  @override
  void initState() {
    super.initState();
    load();
  }

  /// Each part loads on its own: a non-member still sees the group and members.
  Future<void> load() async {
    setState(() {
      loading = true;
      problem = null;
    });
    try {
      final fresh = await widget.repository.groupById(group.id);
      if (fresh == null) {
        if (mounted) Navigator.of(context).maybePop();
        return;
      }
      final mine = await widget.repository.member(group.id, userId);
      final everyone = await widget.repository.members(group.id);
      final isActive = mine?.status == MembershipStatus.active;
      final isManager = isActive && (mine!.role == GroupMemberRole.owner || mine.role == GroupMemberRole.admin);
      final p = isActive ? await widget.repository.meetingPoints(group.id, viewerId: userId) : const <MeetingPoint>[];
      final q = isActive ? await widget.repository.polls(group.id, viewerId: userId) : const <GroupPoll>[];
      final r = isManager ? await widget.repository.pendingRequests(group.id, actorId: userId) : const <GroupMember>[];
      final i = isManager ? await widget.repository.invitations(group.id, actorId: userId) : const <GroupInvitation>[];
      final m = isActive
          ? await widget.repository.messages(group.id, viewerId: userId, limit: 200)
          : const <GroupMessage>[];
      if (!mounted) return;
      setState(() {
        group = fresh;
        me = mine;
        members = everyone;
        points = p;
        polls = q;
        requests = r;
        invitations = i;
        lastMessage = m.lastOrNull;
        messageCount = m.length;
        loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          loading = false;
          problem = e is GroupsRepositoryException ? e.message : 'This group could not be loaded.';
        });
      }
    }
  }

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    try {
      await action();
      if (done != null && mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(done)));
      await load();
    } catch (e) {
      if (mounted) showGroupsError(context, e);
    }
  }

  void _openChat(BuildContext context) => Navigator.of(context)
      .push(
        MaterialPageRoute<void>(
          builder: (_) => GroupChatPage(
            repository: widget.repository,
            group: group,
            session: widget.session,
            translate: widget.translate,
          ),
        ),
      )
      .then((_) => load());

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final status = switch (me?.status) {
      MembershipStatus.active => switch (me!.role) {
        GroupMemberRole.owner => 'You are the owner',
        GroupMemberRole.admin => 'You are an admin',
        GroupMemberRole.member => 'You are a member',
      },
      MembershipStatus.requested => 'Your request to join is waiting for an admin',
      MembershipStatus.declined => 'Your request was declined',
      MembershipStatus.invited => 'You were invited',
      null =>
        group.visibility == GroupVisibility.public
            ? 'Public group · anyone can join'
            : 'Private group · join on request or invitation',
    };
    final sections = <Widget>[
      if (problem != null) ...[
        NomadErrorCard(message: problem!, actionLabel: 'Retry', onAction: load),
        const SizedBox(height: 12),
      ],
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          NomadPill(group.visibility == GroupVisibility.public ? 'Public' : 'Private'),
          NomadPill('${members.length}/${group.maxMembers} members'),
          NomadPill(group.status.name),
        ],
      ),
      const SizedBox(height: 8),
      NomadText(status, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
      const SizedBox(height: 18),
      if (manager && requests.isNotEmpty)
        _block('Requests to join', [
          for (final r in requests)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(child: Text(initialOf(r.displayName))),
              title: Text(r.displayName),
              subtitle: const Text('Wants to join'),
              trailing: Wrap(
                children: [
                  IconButton(
                    tooltip: 'Decline',
                    icon: const Icon(Icons.close),
                    onPressed: () => _run(
                      () => widget.repository.decideMembership(group.id, r.userId, actorId: userId, accept: false),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Accept',
                    icon: const Icon(Icons.check),
                    onPressed: () => _run(
                      () => widget.repository.decideMembership(group.id, r.userId, actorId: userId, accept: true),
                      done: '${r.displayName} joined.',
                    ),
                  ),
                ],
              ),
            ),
        ]),
      _block('Members', [
        for (final member in members)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(child: Text(initialOf(member.displayName))),
            title: Text(member.userId == userId ? '${member.displayName} (you)' : member.displayName),
            subtitle: Text(member.role.name),
            trailing: manager && member.role != GroupMemberRole.owner && member.userId != userId
                ? PopupMenuButton<String>(
                    tooltip: 'Manage member',
                    onSelected: (choice) {
                      switch (choice) {
                        case 'admin':
                          _run(
                            () => widget.repository.setRole(
                              group.id,
                              member.userId,
                              GroupMemberRole.admin,
                              actorId: userId,
                            ),
                          );
                        case 'member':
                          _run(
                            () => widget.repository.setRole(
                              group.id,
                              member.userId,
                              GroupMemberRole.member,
                              actorId: userId,
                            ),
                          );
                        default:
                          _confirm(
                            'Remove ${member.displayName}?',
                            'They leave the group and lose access to its meeting points and polls.',
                            'Remove',
                            () => _run(() => widget.repository.removeMember(group.id, member.userId, actorId: userId)),
                          );
                      }
                    },
                    itemBuilder: (_) => [
                      if (member.role != GroupMemberRole.admin)
                        const PopupMenuItem(value: 'admin', child: Text('Make admin')),
                      if (member.role == GroupMemberRole.admin)
                        const PopupMenuItem(value: 'member', child: Text('Make member')),
                      const PopupMenuItem(value: 'remove', child: Text('Remove from group')),
                    ],
                  )
                : null,
          ),
      ], empty: loading ? 'Loading…' : 'No members yet.'),
      if (active) ...[
        _block('Meeting points', [
          for (final point in points)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.flag_outlined),
              title: Text(point.name),
              subtitle: Text(
                [
                  if (point.at != null) 'Meet ${_meetTime(point.at!)}',
                  point.address.isEmpty
                      ? '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}'
                      : point.address,
                ].join('\n'),
              ),
              onTap: () => showPlaceSheet(
                context,
                kind: 'Meeting point',
                title: point.name,
                point: LatLng(point.latitude, point.longitude),
                details: [
                  if (point.at != null) 'Meet ${_meetTime(point.at!)}',
                  point.address,
                  point.description,
                ].where((s) => s.trim().isNotEmpty).join('\n'),
              ),
              trailing: manager || point.creatorId == userId
                  ? IconButton(
                      tooltip: 'Delete meeting point',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _confirm(
                        'Delete ${point.name}?',
                        'The meeting point is removed for everyone in the group.',
                        'Delete',
                        () => _run(() => widget.repository.deleteMeetingPoint(point.id, actorId: userId)),
                      ),
                    )
                  : null,
            ),
          if (manager) NomadButton.secondary(label: 'Add meeting point', onPressed: () => _addPoint(context)),
        ]),
        _block('Polls', [
          for (final poll in polls)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: PollCard(
                poll: poll,
                userId: userId,
                canClose: manager || poll.creatorId == userId,
                repository: widget.repository,
                onChanged: load,
              ),
            ),
          if (manager) NomadButton.secondary(label: 'Create a poll', onPressed: () => _addPoll(context)),
        ]),
        _block('Chat', [
          if (lastMessage case final last?)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.chat_bubble_outline),
              title: Text(last.authorId == userId ? 'You' : last.authorName),
              subtitle: Text(last.body, maxLines: 2, overflow: TextOverflow.ellipsis),
              trailing: NomadText('$messageCount', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
              onTap: () => _openChat(context),
            )
          else
            NomadText('No messages yet.', spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
          const SizedBox(height: 6),
          NomadButton.secondary(label: 'Open chat', onPressed: () => _openChat(context)),
        ]),
      ],
      if (manager)
        _block('Invitations', [
          for (final invitation in invitations)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(invitation.valid ? Icons.qr_code_2 : Icons.block),
              title: Text(invitation.token),
              subtitle: Text(
                invitation.revokedAt != null
                    ? 'Revoked'
                    : invitation.valid
                    ? 'Valid until ${_date(invitation.expiresAt)}'
                    : 'Expired',
              ),
              trailing: invitation.valid
                  ? Wrap(
                      children: [
                        IconButton(
                          tooltip: 'Show QR code',
                          icon: const Icon(Icons.qr_code),
                          onPressed: () => showDialog<void>(
                            context: context,
                            builder: (_) => InvitationDialog(group: group, invitation: invitation),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Revoke invitation',
                          icon: const Icon(Icons.link_off),
                          onPressed: () => _run(
                            () => widget.repository.revokeInvitation(invitation.id, actorId: userId),
                            done: 'Invitation revoked.',
                          ),
                        ),
                      ],
                    )
                  : null,
            ),
          NomadButton.secondary(label: 'New invitation (QR code)', onPressed: () => _invite(context)),
        ], empty: 'No invitations yet.'),
      Row(
        children: [
          Expanded(
            child: NomadButton(label: 'Open map', onPressed: active ? () => _openMap(context) : null),
          ),
        ],
      ),
      const SizedBox(height: 12),
      if (me == null || me!.status == MembershipStatus.declined)
        NomadButton.secondary(
          label: group.visibility == GroupVisibility.public ? 'Join group' : 'Ask to join',
          onPressed: () => _run(
            () => widget.repository.join(
              group.id,
              userId: userId,
              displayName: widget.session?.displayName ?? 'Traveller',
            ),
            done: group.visibility == GroupVisibility.public
                ? 'You joined ${group.name}.'
                : 'Request sent to the group admins.',
          ),
        )
      else if (me!.status == MembershipStatus.requested)
        NomadButton.ghost(
          label: 'Withdraw request',
          onPressed: () => _run(() => widget.repository.leave(group.id, userId: userId), done: 'Request withdrawn.'),
        )
      else if (!owner)
        NomadButton.ghost(
          label: 'Leave group',
          onPressed: () =>
              _confirm('Leave ${group.name}?', 'You can join again later if the group allows it.', 'Leave', () async {
                try {
                  await widget.repository.leave(group.id, userId: userId);
                  if (mounted) Navigator.of(context).maybePop();
                } catch (e) {
                  if (mounted) showGroupsError(context, e);
                }
              }),
        ),
      if (owner) ...[
        const SizedBox(height: 12),
        NomadButton(
          label: 'Delete group',
          variant: NomadButtonVariant.destructive,
          compact: true,
          onPressed: () => _confirm('Delete ${group.name}?', 'The group, its members, meeting points, polls, invitations and messages are removed for everyone. This cannot be undone.', 'Delete', () async {
            try {
              await widget.repository.deleteGroup(group.id, actorId: userId);
              if (mounted) Navigator.of(context).maybePop();
            } catch (e) {
              if (mounted) showGroupsError(context, e);
            }
          }),
        ),
      ],
    ];
    return Scaffold(
      backgroundColor: c.surfaceGround,
      body: RefreshIndicator(
        onRefresh: load,
        child: CustomScrollView(
          slivers: [
            NomadSliverAppBar(
              kicker: 'TRAVEL GROUP',
              title: group.name,
              onBack: () => Navigator.pop(context),
              actions: [
                if (manager)
                  NomadAppBarAction(icon: NomadGlyphs.tag, label: 'Edit group', onPressed: () => _edit(context)),
              ],
            ),
            SliverPadding(
              padding: EdgeInsets.all(NomadLayout.of(context).screenMargin),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  if (group.destination.isNotEmpty) NomadText(group.destination, spec: NomadTypeTokens.titleM),
                  if (group.startDate != null)
                    NomadText(
                      [_date(group.startDate!), if (group.endDate != null) _date(group.endDate!)].join(' – '),
                      spec: NomadTypeTokens.bodyS,
                      color: c.inkSecondary,
                    ),
                  const SizedBox(height: 8),
                  if (group.description.isNotEmpty) NomadText(group.description, spec: NomadTypeTokens.bodyM),
                  const SizedBox(height: 12),
                  ...sections,
                  const SizedBox(height: 40),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _date(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Widget _block(String title, List<Widget> children, {String empty = 'Nothing here yet.'}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      NomadText(title, spec: NomadTypeTokens.labelMicro, color: context.nomadColors.inkTertiary),
      const SizedBox(height: 8),
      NomadCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children.isEmpty ? [NomadNotice(empty)] : children,
        ),
      ),
      const SizedBox(height: 18),
    ],
  );

  void _confirm(String title, String body, String action, Future<void> Function() onYes) => showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            Navigator.pop(dialogContext);
            onYes();
          },
          child: Text(action),
        ),
      ],
    ),
  );

  Future<void> _edit(BuildContext context) async {
    final draft = await showModalBottomSheet<GroupDraft>(
      context: context,
      isScrollControlled: true,
      builder: (_) => GroupForm(initial: group),
    );
    if (draft == null) return;
    await _run(
      () => widget.repository.updateGroup(
        group.copyWith(
          name: draft.name,
          description: draft.description,
          destination: draft.destination,
          maxMembers: draft.maxMembers,
          visibility: draft.visibility,
        ),
        actorId: userId,
      ),
      done: 'Group updated.',
    );
  }

  Future<void> _addPoint(BuildContext context) async {
    final draft = await showModalBottomSheet<_PointDraft>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _PointForm(),
    );
    if (draft == null) return;
    await _run(
      () => widget.repository
          .createMeetingPoint(
            MeetingPoint(
              id: 'point-${DateTime.now().microsecondsSinceEpoch}',
              groupId: group.id,
              creatorId: userId,
              name: draft.name,
              description: draft.description,
              latitude: draft.latitude,
              longitude: draft.longitude,
              address: draft.address,
              at: draft.at,
              status: 'planned',
            ),
            actorId: userId,
          )
          .then((_) {}),
      done: 'Meeting point added.',
    );
  }

  Future<void> _addPoll(BuildContext context) async {
    final draft = await showModalBottomSheet<_PollDraft>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _PollForm(),
    );
    if (draft == null) return;
    await _run(
      () => widget.repository
          .createPoll(
            groupId: group.id,
            creatorId: userId,
            question: draft.question,
            options: draft.options,
            multipleChoice: draft.multipleChoice,
          )
          .then((_) {}),
      done: 'Poll created.',
    );
  }

  Future<void> _invite(BuildContext context) async {
    try {
      final invitation = await widget.repository.createInvitation(group.id, creatorId: userId);
      await load();
      if (context.mounted) {
        await showDialog<void>(
          context: context,
          builder: (_) => InvitationDialog(group: group, invitation: invitation),
        );
      }
    } catch (e) {
      if (context.mounted) showGroupsError(context, e);
    }
  }

  void _openMap(BuildContext context) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => GroupsMapPage(repository: widget.repository, session: widget.session, group: group),
    ),
  );
}

class PollCard extends StatefulWidget {
  const PollCard({
    super.key,
    required this.poll,
    required this.userId,
    required this.repository,
    required this.onChanged,
    this.canClose = false,
  });
  final GroupPoll poll;
  final String userId;
  final GroupsRepository repository;
  final VoidCallback onChanged;
  final bool canClose;
  @override
  State<PollCard> createState() => _PollState();
}

class _PollState extends State<PollCard> {
  Set<String> selected = {};
  Set<String> mine = {};

  @override
  void initState() {
    super.initState();
    _loadMine();
  }

  @override
  void didUpdateWidget(PollCard old) {
    super.didUpdateWidget(old);
    if (old.poll != widget.poll) _loadMine();
  }

  Future<void> _loadMine() async {
    try {
      final votes = await widget.repository.myVotes(widget.poll.id, userId: widget.userId);
      if (mounted) {
        setState(() {
          mine = votes;
          selected = {...votes};
        });
      }
    } catch (_) {}
  }

  void _toggle(String id) => setState(() {
    if (widget.poll.multipleChoice) {
      selected.contains(id) ? selected.remove(id) : selected.add(id);
    } else {
      selected = {id};
    }
  });

  @override
  Widget build(BuildContext context) {
    final poll = widget.poll;
    final c = context.nomadColors;
    final total = poll.votes.values.fold<int>(0, (a, b) => a + b);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NomadText(poll.question, spec: NomadTypeTokens.titleM),
        NomadText(
          [
            poll.multipleChoice ? 'Choose any' : 'Choose one',
            poll.open ? 'open' : 'closed',
            '$total ${total == 1 ? 'vote' : 'votes'}',
          ].join(' · '),
          spec: NomadTypeTokens.bodyS,
          color: c.inkSecondary,
        ),
        for (final option in poll.options)
          InkWell(
            onTap: poll.open ? () => _toggle(option.id) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Icon(
                    poll.multipleChoice
                        ? (selected.contains(option.id) ? Icons.check_box : Icons.check_box_outline_blank)
                        : (selected.contains(option.id) ? Icons.radio_button_checked : Icons.radio_button_unchecked),
                    size: 20,
                    color: poll.open ? c.inkPrimary : c.inkTertiary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(option.label),
                        const SizedBox(height: 4),
                        LinearProgressIndicator(
                          value: total == 0 ? 0 : (poll.votes[option.id] ?? 0) / total,
                          minHeight: 6,
                          backgroundColor: c.surfaceGround,
                          color: c.accentMeadow,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('${poll.votes[option.id] ?? 0}'),
                ],
              ),
            ),
          ),
        if (mine.isNotEmpty) NomadText('You voted.', spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (poll.open)
              NomadButton(
                label: mine.isEmpty ? 'Vote' : 'Change vote',
                compact: true,
                onPressed: selected.isEmpty
                    ? null
                    : () async {
                        try {
                          await widget.repository.vote(poll.id, selected.toList(), userId: widget.userId);
                          widget.onChanged();
                        } catch (e) {
                          if (context.mounted) showGroupsError(context, e);
                        }
                      },
              ),
            if (poll.open && widget.canClose)
              NomadButton.secondary(
                label: 'Close poll',
                compact: true,
                onPressed: () async {
                  try {
                    await widget.repository.closePoll(poll.id, actorId: widget.userId);
                    widget.onChanged();
                  } catch (e) {
                    if (context.mounted) showGroupsError(context, e);
                  }
                },
              ),
          ],
        ),
      ],
    );
  }
}

class _PointDraft {
  const _PointDraft({
    required this.name,
    required this.description,
    required this.address,
    required this.latitude,
    required this.longitude,
    this.at,
  });
  final String name, description, address;
  final double latitude, longitude;
  final DateTime? at;
}

class _PointForm extends StatefulWidget {
  const _PointForm();
  @override
  State<_PointForm> createState() => _PointFormState();
}

/// No coordinates are filled in for the person: a meeting point needs a real
/// position they typed (e.g. copied from a maps app).
class _PointFormState extends State<_PointForm> {
  final name = TextEditingController(),
      description = TextEditingController(),
      address = TextEditingController(),
      lat = TextEditingController(),
      lon = TextEditingController();
  String? problem;
  DateTime? at;

  @override
  void dispose() {
    for (final c in [name, description, address, lat, lon]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GroupsSheet(
    title: 'Add meeting point',
    children: [
      NomadTextField(label: 'Name', controller: name),
      const SizedBox(height: 12),
      NomadTextField(label: 'Address (optional)', controller: address),
      const SizedBox(height: 12),
      NomadTextField(label: 'Description (optional)', controller: description, minLines: 2, maxLines: 3),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: NomadTextField(
              label: 'Latitude',
              hint: 'e.g. 38.7139',
              controller: lat,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: NomadTextField(
              label: 'Longitude',
              hint: 'e.g. -9.1394',
              controller: lon,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            ),
          ),
        ],
      ),
      const SizedBox(height: 6),
      NomadButton.secondary(
        label: 'Pick on map, search or use my location',
        compact: true,
        expand: true,
        onPressed: () async {
          final la = double.tryParse(lat.text.trim().replaceAll(',', '.'));
          final lo = double.tryParse(lon.text.trim().replaceAll(',', '.'));
          final picked = await Navigator.of(context).push<PickedLocation>(
            MaterialPageRoute(
              builder: (_) => MapLocationPicker(
                title: 'Meeting point',
                initial: isValidCoordinate(la, lo) ? LatLng(la!, lo!) : null,
              ),
            ),
          );
          if (picked == null || !mounted) return;
          setState(() {
            lat.text = picked.point.latitude.toStringAsFixed(6);
            lon.text = picked.point.longitude.toStringAsFixed(6);
            if (address.text.trim().isEmpty && picked.label.isNotEmpty && picked.label != 'My position') {
              address.text = picked.label;
            }
            problem = null;
          });
        },
      ),
      const SizedBox(height: 6),
      NomadText(
        'Pick the place on the map, or copy the position from a maps app. NOMAD never guesses where a meeting point is.',
        spec: NomadTypeTokens.bodyS,
        color: context.nomadColors.inkTertiary,
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.schedule),
        title: const Text('Meeting time (optional)'),
        subtitle: Text(at == null ? 'No time set' : _meetTime(at!)),
        trailing: at == null
            ? null
            : IconButton(
                tooltip: 'Clear the time',
                onPressed: () => setState(() => at = null),
                icon: const Icon(Icons.close),
              ),
        onTap: () async {
          final now = DateTime.now();
          final date = await showDatePicker(
            context: context,
            firstDate: DateTime(now.year, now.month, now.day),
            lastDate: DateTime(now.year + 3),
            initialDate: at ?? now,
          );
          if (date == null || !context.mounted) return;
          final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(at ?? now));
          if (time != null) setState(() => at = DateTime(date.year, date.month, date.day, time.hour, time.minute));
        },
      ),
      if (problem != null) ...[const SizedBox(height: 8), NomadNotice(problem!, problem: true)],
      const SizedBox(height: 12),
      NomadButton(
        label: 'Save point',
        expand: true,
        onPressed: () {
          final latitude = double.tryParse(lat.text.trim().replaceAll(',', '.'));
          final longitude = double.tryParse(lon.text.trim().replaceAll(',', '.'));
          if (name.text.trim().isEmpty) return setState(() => problem = 'Give the meeting point a name.');
          if (!isValidCoordinate(latitude, longitude)) {
            return setState(
              () => problem = 'Enter a latitude between −90 and 90 and a longitude between −180 and 180.',
            );
          }
          Navigator.pop(
            context,
            _PointDraft(
              name: name.text.trim(),
              description: description.text.trim(),
              address: address.text.trim(),
              latitude: latitude!,
              longitude: longitude!,
              at: at,
            ),
          );
        },
      ),
    ],
  );
}

class _PollDraft {
  const _PollDraft({required this.question, required this.options, required this.multipleChoice});
  final String question;
  final List<String> options;
  final bool multipleChoice;
}

class _PollForm extends StatefulWidget {
  const _PollForm();
  @override
  State<_PollForm> createState() => _PollFormState();
}

class _PollFormState extends State<_PollForm> {
  final question = TextEditingController();
  final options = [TextEditingController(), TextEditingController()];
  bool multiple = false;
  String? problem;

  @override
  void dispose() {
    question.dispose();
    for (final o in options) {
      o.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GroupsSheet(
    title: 'Create a poll',
    children: [
      NomadTextField(label: 'Question', controller: question),
      for (var i = 0; i < options.length; i++) ...[
        const SizedBox(height: 12),
        NomadTextField(label: 'Option ${i + 1}', controller: options[i]),
      ],
      if (options.length < 8)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => options.add(TextEditingController())),
            icon: const Icon(Icons.add),
            label: const Text('Add option'),
          ),
        ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: multiple,
        onChanged: (v) => setState(() => multiple = v),
        title: const Text('Allow several choices'),
      ),
      if (problem != null) ...[NomadNotice(problem!, problem: true), const SizedBox(height: 8)],
      NomadButton(
        label: 'Create poll',
        expand: true,
        onPressed: () {
          final labels = [
            for (final o in options)
              if (o.text.trim().isNotEmpty) o.text.trim(),
          ];
          if (question.text.trim().isEmpty || labels.length < 2) {
            return setState(() => problem = 'Add a question and at least two options.');
          }
          Navigator.pop(context, _PollDraft(question: question.text.trim(), options: labels, multipleChoice: multiple));
        },
      ),
    ],
  );
}

class InvitationDialog extends StatelessWidget {
  const InvitationDialog({super.key, required this.group, required this.invitation});
  final TravelGroup group;
  final GroupInvitation invitation;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Invite to ${group.name}'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          label: 'Invitation QR code',
          child: SizedBox(width: 220, height: 220, child: CustomPaint(painter: _InvitationQrPainter(invitation.token))),
        ),
        const SizedBox(height: 12),
        SelectableText(invitation.token),
        const SizedBox(height: 8),
        Text(
          'Valid until ${invitation.expiresAt.toLocal().toString().split(' ').first}. Scan it in NOMAD on another phone (Groups → Join with code), or share the code.',
        ),
      ],
    ),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))],
  );
}

class _InvitationQrPainter extends CustomPainter {
  _InvitationQrPainter(this.value);
  final String value;

  @override
  void paint(Canvas canvas, Size size) {
    final image = QrImage(QrCode.fromData(data: value, errorCorrectLevel: QrErrorCorrectLevel.M));
    final cell = size.shortestSide / image.moduleCount;
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final paint = Paint()..color = Colors.black;
    for (var y = 0; y < image.moduleCount; y++) {
      for (var x = 0; x < image.moduleCount; x++) {
        if (image.isDark(y, x)) {
          canvas.drawRect(Rect.fromLTWH(x * cell, y * cell, cell + .2, cell + .2), paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_InvitationQrPainter oldDelegate) => oldDelegate.value != value;
}

String _meetTime(DateTime t) =>
    '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')} at '
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
