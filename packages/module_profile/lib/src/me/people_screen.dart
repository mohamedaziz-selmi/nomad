import 'dart:typed_data';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../accounts/local_accounts.dart';
import '../accounts/user_account.dart';
import 'account_sheets.dart';
import 'me_widgets.dart';

enum _Filter {
  all('All'),
  travellers('Travellers'),
  staff('Staff'),
  admins('Admins'),
  off('Turned off');

  const _Filter(this.label);
  final String label;

  bool keeps(UserAccount a) => switch (this) {
    all => true,
    travellers => a.role == UserRole.traveller,
    staff => a.role == UserRole.staff,
    admins => a.role == UserRole.admin,
    off => a.disabled,
  };
}

/// Admin: everyone with an account on this phone. Search, filter, open one.
class PeopleScreen extends StatefulWidget {
  const PeopleScreen({super.key, required this.accounts});

  final LocalAccounts accounts;

  @override
  State<PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends State<PeopleScreen> {
  final _search = TextEditingController();
  _Filter _filter = _Filter.all;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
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
          listenable: Listenable.merge([widget.accounts, _search]),
          builder: (context, _) {
            final everyone = widget.accounts.all;
            final q = _search.text.trim().toLowerCase();
            final shown = [
              for (final a in everyone)
                if (_filter.keeps(a) && (q.isEmpty || a.displayName.toLowerCase().contains(q) || a.email.contains(q)))
                  a,
            ];
            final admins = everyone.where((a) => a.role == UserRole.admin).length;
            final staff = everyone.where((a) => a.role == UserRole.staff).length;
            final off = everyone.where((a) => a.disabled).length;
            return CustomScrollView(
              slivers: [
                NomadSliverAppBar(
                  kicker: 'Admin · this phone',
                  title: 'People',
                  backLabel: 'Me',
                  onBack: () => Navigator.of(context).maybePop(),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(m, 4, m, 0),
                  sliver: SliverList.list(
                    children: [
                      NomadText(
                        [
                          '${everyone.length} ${everyone.length == 1 ? 'account' : 'accounts'}',
                          '$admins ${admins == 1 ? 'admin' : 'admins'}',
                          '$staff staff',
                          if (off > 0) '$off turned off',
                        ].join(' · '),
                        spec: NomadTypeTokens.bodyS,
                        color: c.inkSecondary,
                      ),
                      const SizedBox(height: 16),
                      NomadTextField(
                        label: 'Search',
                        controller: _search,
                        hint: 'Name or email',
                        textInputAction: TextInputAction.search,
                      ),
                      const SizedBox(height: 12),
                      NomadChoiceRow<_Filter>(
                        value: _filter,
                        options: [for (final f in _Filter.values) (f, f.label)],
                        onChanged: (f) => setState(() => _filter = f),
                      ),
                      const SizedBox(height: 16),
                    ],
                  ),
                ),
                // Only the admin so far: the gang, waiting for companions (handoff §10).
                if (everyone.length == 1 && q.isEmpty && _filter == _Filter.all)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(m, 0, m, 16),
                    sliver: const SliverToBoxAdapter(child: _OnlyYou()),
                  ),
                if (shown.isEmpty)
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: m),
                    sliver: const SliverToBoxAdapter(
                      child: NomadEmptyState(
                        title: 'Nobody here',
                        message: 'No account matches this search or filter.',
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(m, 0, m, 32 + MediaQuery.paddingOf(context).bottom),
                    sliver: SliverList.separated(
                      itemCount: shown.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, i) => _PersonTile(
                        account: shown[i],
                        photo: widget.accounts.photoOf(shown[i].id),
                        isYou: shown[i].id == widget.accounts.current?.id,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => PersonScreen(accounts: widget.accounts, id: shown[i].id),
                          ),
                        ),
                      ),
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

class _PersonTile extends StatelessWidget {
  const _PersonTile({required this.account, required this.isYou, required this.onTap, this.photo});

  final Uint8List? photo;

  final UserAccount account;
  final bool isYou;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Semantics(
      button: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(NomadRadiusTokens.card),
          child: NomadCard(
            padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
            child: Row(
              children: [
                Avatar(initials: account.initials, role: account.role, size: 44, muted: account.disabled, photo: photo),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NomadText(
                        account.displayName,
                        spec: NomadTypeTokens.titleM,
                        color: account.disabled ? c.inkSecondary : c.inkPrimary,
                        maxLines: 1,
                      ),
                      const SizedBox(height: 2),
                      NomadText(account.email, spec: NomadTypeTokens.bodyS, color: c.inkSecondary, maxLines: 1),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          NomadPill(account.role.label, strong: account.role != UserRole.traveller),
                          if (isYou) const NomadPill('You'),
                          if (account.disabled) const NomadPill('Turned off'),
                        ],
                      ),
                    ],
                  ),
                ),
                Transform.flip(flipX: true, child: NomadIcon(NomadGlyphs.back, size: 18, color: c.inkTertiary)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Admin: one account. Role, access, temporary password, history, delete.
class PersonScreen extends StatefulWidget {
  const PersonScreen({super.key, required this.accounts, required this.id});

  final LocalAccounts accounts;
  final String id;

  @override
  State<PersonScreen> createState() => _PersonScreenState();
}

class _PersonScreenState extends State<PersonScreen> {
  late Future<List<AccountEvent>> _history = widget.accounts.activity(widget.id);
  String? _problem;
  bool _busy = false;

  /// Runs an admin action; shows its problem inline and refreshes the history.
  Future<void> _act(Future<AccountOutcome<Object?>> Function() action) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    final r = await action();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _problem = r.problem?.message;
      _history = widget.accounts.activity(widget.id);
    });
  }

  Future<void> _temporaryPassword(UserAccount a) async {
    final r = await widget.accounts.setTemporaryPassword(a.id);
    if (!mounted) return;
    setState(() {
      _problem = r.problem?.message;
      _history = widget.accounts.activity(widget.id);
    });
    if (r.value case final temp?) {
      await showNomadSheet<void>(
        context: context,
        builder: (_) => TemporaryPasswordSheet(name: a.displayName.split(' ').first, password: temp),
      );
    }
  }

  void _confirmDelete(UserAccount a) => unawaited(
    showNomadDialog<void>(
      context: context,
      title: 'Delete ${a.displayName}?',
      body: 'Their account and everything NOMAD stored under it on this phone, including their medical details, are removed for good.',
      primaryLabel: 'Delete',
      secondaryLabel: 'Keep',
      onPrimary: () async {
        final navigator = Navigator.of(context);
        final r = await widget.accounts.deleteAccount(a.id);
        if (!mounted) return;
        if (r.ok) {
          navigator.pop();
        } else {
          setState(() => _problem = r.problem!.message);
        }
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    // Dense list: the Kit tag tucks into the bar instead of covering rows.
    return DockKit(
      child: Material(
        color: c.surfaceGround,
        child: ListenableBuilder(
          listenable: widget.accounts,
          builder: (context, _) {
            final a = widget.accounts.byId(widget.id);
            // Deleted while open (the list pops this screen right after).
            if (a == null) return const SizedBox.shrink();
            final isYou = a.id == widget.accounts.current?.id;
            final lastAdmin = a.role == UserRole.admin && !a.disabled && widget.accounts.activeAdmins <= 1;
            final names = {for (final p in widget.accounts.all) p.id: p.displayName};
            return CustomScrollView(
              slivers: [
                NomadSliverAppBar(
                  kicker: '${a.role.label} · ${a.disabled ? 'turned off' : 'can sign in'}',
                  title: a.displayName,
                  backLabel: 'People',
                  onBack: () => Navigator.of(context).maybePop(),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(m, 8, m, 32 + MediaQuery.paddingOf(context).bottom),
                  sliver: SliverList.list(
                    children: [
                      IdentityHeader(
                        account: a,
                        tags: [if (isYou) const NomadPill('You')],
                        photo: widget.accounts.photoOf(a.id),
                      ),
                      if (_problem case final p?) ...[const SizedBox(height: 16), NomadNotice(p, problem: true)],
                      NomadSection(
                        title: 'Details',
                        children: [
                          NomadLinkRow(title: 'Phone', value: a.phone ?? 'Not added', missing: a.phone == null),
                          NomadLinkRow(
                            title: 'Home city',
                            value: a.homeCity ?? 'Not added',
                            missing: a.homeCity == null,
                          ),
                          NomadLinkRow(title: 'Account created', value: MeFormat.date(a.createdAt)),
                          NomadLinkRow(
                            title: 'Last signed in',
                            value: a.lastSignInAt == null ? 'Never' : MeFormat.moment(a.lastSignInAt!),
                            missing: a.lastSignInAt == null,
                          ),
                        ],
                      ),
                      if (isYou)
                        NomadSection(
                          title: 'Access',
                          children: [
                            NomadText(
                              'This is you. Change your own password or delete your account from Me, where your password is asked first.',
                              spec: NomadTypeTokens.bodyS,
                              color: c.inkSecondary,
                            ),
                          ],
                        )
                      else ...[
                        NomadSection(
                          title: 'Role',
                          children: [
                            const SizedBox(height: 4),
                            NomadChoiceRow<UserRole>(
                              value: a.role,
                              options: [for (final r in UserRole.values) (r, r.label)],
                              onChanged: _busy ? null : (r) => unawaited(_act(() => widget.accounts.setRole(a.id, r))),
                            ),
                            const SizedBox(height: 8),
                            NomadText(
                              switch (a.role) {
                                UserRole.traveller => 'Uses NOMAD for their own trips.',
                                UserRole.staff => 'Also handles complaints and reviews in Feedback & Support.',
                                UserRole.admin => 'Also manages the people on this phone.',
                              },
                              spec: NomadTypeTokens.bodyS,
                              color: c.inkTertiary,
                            ),
                          ],
                        ),
                        NomadSection(
                          title: 'Access',
                          children: [
                            MergeSemantics(
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const NomadText('Can sign in', spec: NomadTypeTokens.titleM),
                                        const SizedBox(height: 2),
                                        NomadText(
                                          lastAdmin
                                              ? 'The only admin stays on.'
                                              : 'Turned off keeps their data but blocks sign-in.',
                                          spec: NomadTypeTokens.bodyS,
                                          color: c.inkSecondary,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Switch(
                                    value: !a.disabled,
                                    activeTrackColor: c.accentMeadow,
                                    onChanged: _busy || lastAdmin
                                        ? null
                                        : (on) =>
                                              unawaited(_act(() => widget.accounts.setDisabled(a.id, disabled: !on))),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                            NomadLinkRow(
                              title: 'Forgot their password and recovery code?',
                              value: 'Set a temporary password',
                              onTap: () => unawaited(_temporaryPassword(a)),
                            ),
                          ],
                        ),
                      ],
                      NomadSection(
                        title: 'Activity',
                        children: [
                          FutureBuilder<List<AccountEvent>>(
                            future: _history,
                            builder: (context, snap) {
                              final events = snap.data;
                              if (events == null) return const NomadSkeleton(lines: 2);
                              if (events.isEmpty) {
                                return NomadText('Nothing yet.', spec: NomadTypeTokens.bodyS, color: c.inkTertiary);
                              }
                              return Column(
                                children: [for (final e in events) _EventRow(event: e, actor: names[e.actorId])],
                              );
                            },
                          ),
                        ],
                      ),
                      if (!isYou) ...[
                        const SizedBox(height: 28),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: NomadButton(
                            label: 'Delete account',
                            variant: NomadButtonVariant.destructive,
                            compact: true,
                            onPressed: lastAdmin ? null : () => _confirmDelete(a),
                          ),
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

class _EventRow extends StatelessWidget {
  const _EventRow({required this.event, this.actor});

  final AccountEvent event;
  final String? actor;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final by = event.actorId != null && event.actorId != event.userId ? actor ?? 'a deleted admin' : null;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 104,
              child: NomadText(MeFormat.moment(event.at), spec: NomadTypeTokens.monoM, color: c.inkTertiary),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NomadText(event.type.label, spec: NomadTypeTokens.bodyM),
                  if (event.detail != null || by != null)
                    NomadText(
                      [?event.detail, if (by != null) 'by $by'].join(' · '),
                      spec: NomadTypeTokens.bodyS,
                      color: c.inkSecondary,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OnlyYou extends StatelessWidget {
  const _OnlyYou();

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final mq = MediaQuery.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(NomadRadiusTokens.card),
      child: ColoredBox(
        color: c.surfaceCard,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ExcludeSemantics(
              child: AspectRatio(
                aspectRatio: 1440 / 816,
                child: Image(
                  image: ResizeImage(
                    const AssetImage('assets/art/companions-pixel.webp', package: 'module_profile'),
                    width: (mq.size.width * mq.devicePixelRatio).round(),
                    allowUpscaling: false,
                  ),
                  fit: BoxFit.cover,
                  // Pixel art: keep the pixels crisp.
                  filterQuality: FilterQuality.none,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const NomadText('Only you so far', spec: NomadTypeTokens.titleL),
                  const SizedBox(height: 4),
                  NomadText(
                    'Everyone who creates an account on this phone appears here. You can make them staff or another admin.',
                    spec: NomadTypeTokens.bodyS,
                    color: c.inkSecondary,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
