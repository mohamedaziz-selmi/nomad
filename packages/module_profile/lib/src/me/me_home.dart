import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../accounts/local_accounts.dart';
import '../accounts/user_account.dart';
import '../travelers/travelers_screens.dart';
import '../travelers/travelers_store.dart';
import 'account_sheets.dart';
import 'me_widgets.dart';
import 'people_screen.dart';

/// Me (`/me`): who's signed in, their profile and security, and — for an
/// admin — the people on this phone. A full destination with its own back
/// stack, opened from the avatar chip and the Kit header.
class MeHome extends StatefulWidget {
  const MeHome({super.key, required this.accounts, this.travelers, this.sync});

  final LocalAccounts accounts;

  /// Groups and events sync; null (no server) hides the section.
  final SyncEngine? sync;

  /// Travelers, documents and companions; null hides the section.
  final TravelersStore? travelers;

  @override
  State<MeHome> createState() => _MeHomeState();
}

class _MeHomeState extends State<MeHome> {
  Widget _syncSection(BuildContext context, UserAccount me, SyncEngine sync) => ListenableBuilder(
    listenable: sync,
    builder: (context, _) {
      final c = context.nomadColors;
      final accounts = widget.accounts;
      final online = accounts.isOnline(me.id);
      final newCode = accounts.newRecoveryCode(me.id);
      return NomadSection(
        title: 'Online account',
        children: [
          if (newCode != null) ...[
            const NomadNotice(
              'Your account is now online. It has a new recovery code: the old one no longer works online.',
            ),
            const SizedBox(height: 8),
            NomadButton(
              label: 'Show my new recovery code',
              compact: true,
              onPressed: () async {
                await showDialog<void>(
                  context: context,
                  builder: (dialog) => AlertDialog(
                    title: const Text('Your recovery code'),
                    content: NomadSecretCode(code: newCode, caption: 'Shown once. Keep it somewhere safe.'),
                    actions: [FilledButton(onPressed: () => Navigator.pop(dialog), child: const Text('I saved it'))],
                  ),
                );
                accounts.forgetNewRecoveryCode(me.id);
                if (mounted) setState(() {});
              },
            ),
            const SizedBox(height: 8),
          ],
          if (!online)
            NomadText(
              'This account is on this phone only. Sign out, then sign in again while online: it goes online with '
              'your groups and events, and you can use it on another phone.',
              spec: NomadTypeTokens.bodyS,
              color: c.inkSecondary,
            )
          else ...[
            NomadLinkRow(
              title: 'Groups and events',
              value: sync.lastSyncedAt == null
                  ? (sync.active ? 'Syncing…' : 'Not synced yet')
                  : 'Synced ${MeFormat.moment(sync.lastSyncedAt!)}'
                        '${sync.pending > 0 ? ' · ${sync.pending} waiting' : ''}',
              onTap: () => unawaited(sync.syncNow()),
            ),
            if (sync.lastError case final error?) NomadText(error, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
            NomadText(
              'Documents, photos and scans stay on this phone: only text (account, groups, events) is online.',
              spec: NomadTypeTokens.bodyS,
              color: c.inkTertiary,
            ),
          ],
        ],
      );
    },
  );

  String? _notice;
  Timer? _clear;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _clear?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _open(Widget Function(BuildContext) form) async {
    final done = await showAccountSheet(context, form);
    if (!mounted || done == null) return;
    setState(() => _notice = done);
    // The confirmation sits at the top: bring it into view.
    if (_scroll.hasClients && _scroll.offset > 0) {
      final motion = NomadMotion.of(context);
      if (motion.reduced) {
        _scroll.jumpTo(0);
      } else {
        unawaited(_scroll.animateTo(0, duration: motion.driftMedium, curve: motion.driftCurve));
      }
    }
    _clear?.cancel();
    _clear = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  /// The pictures over Me: Aang and the gang. Night ones first in the dark theme.
  static List<NomadSlide> slides(Brightness brightness) {
    const scroll = NomadSlide(
      'assets/art/aang-scroll.webp',
      package: 'module_profile',
      focus: Alignment(0, -0.35),
      about: 'Aang airbending, painted as a scroll',
    );
    const gang = NomadSlide(
      'assets/art/companions-pixel.webp',
      package: 'module_profile',
      wide: true,
      about: 'Aang and his friends riding Appa, in pixel art',
    );
    const sunset = NomadSlide(
      'assets/art/appa-sunset-wide.webp',
      package: 'module_profile',
      wide: true,
      focus: Alignment(0.1, 0),
      about: 'Appa flying across the setting sun',
    );
    const sky = NomadSlide(
      'assets/art/aang-katara-sky.webp',
      package: 'nomad_ui',
      focus: Alignment(0, 0.32),
      about: 'Aang and Katara watching the sky',
    );
    const iceberg = NomadSlide(
      'assets/art/aang-iceberg.webp',
      package: 'nomad_ui',
      focus: Alignment(0, -0.2),
      about: 'Aang glowing inside the iceberg',
    );
    return brightness == Brightness.dark ? const [iceberg, sunset, scroll, gang] : const [scroll, gang, sky, sunset];
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final layout = NomadLayout.of(context);
    final m = layout.screenMargin;
    final mq = MediaQuery.of(context);
    final host = ShellHost.maybeOf(context);
    // Like Journey: no art with very large text or on short screens.
    final hero = layout.heroHeight > 0 ? (mq.size.height * 0.4).clamp(240.0, 400.0) : 0.0;
    // Dense list: the Kit tag tucks into the bar instead of covering rows.
    return DockKit(
      child: Material(
        color: c.surfaceGround,
        child: ListenableBuilder(
          listenable: widget.accounts,
          builder: (context, _) {
            final session = widget.accounts.session.value;
            final me = widget.accounts.current;
            return CustomScrollView(
              controller: _scroll,
              slivers: [
                if (hero > 0) ...[
                  SliverToBoxAdapter(
                    child: NomadHeroSlides(
                      slides: slides(Theme.of(context).brightness),
                      height: hero,
                      backLabel: 'Journey',
                      onBack: host == null ? null : () => host.goToTab('journey'),
                    ),
                  ),
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: m),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          NomadText(
                            me == null ? 'Using NOMAD offline' : 'Your account · on this phone',
                            spec: NomadTypeTokens.labelKicker,
                            color: c.inkTertiary,
                          ),
                          const SizedBox(height: 6),
                          Semantics(header: true, child: const NomadText('Me', spec: NomadTypeTokens.displayM)),
                        ],
                      ),
                    ),
                  ),
                ] else
                  NomadSliverAppBar(
                    kicker: me == null ? 'Using NOMAD offline' : 'Your account · on this phone',
                    title: 'Me',
                    backLabel: 'Journey',
                    onBack: host == null ? null : () => host.goToTab('journey'),
                  ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(m, 8, m, 32 + MediaQuery.paddingOf(context).bottom),
                  sliver: SliverList.list(
                    children: [
                      if (_notice case final n?) ...[NomadNotice(n), const SizedBox(height: 16)],
                      if (me != null) ..._account(context, me) else ..._offline(context, session),
                      if (widget.travelers case final store? when session != null)
                        NomadSection(
                          title: 'Travel',
                          children: [
                            NomadLinkRow(
                              title: 'Travelers & documents',
                              value: store.secure
                                  ? 'Profiles, document wallet, companions'
                                  : 'Not available on this device',
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => TravelersHome(store: store, accounts: widget.accounts),
                                ),
                              ),
                            ),
                          ],
                        ),
                      NomadSection(
                        title: 'App',
                        children: [
                          if (host != null) NomadLinkRow(title: 'Appearance, SOS, language', onTap: host.openSettings),
                          NomadLinkRow(
                            title: me == null ? 'Sign in or create an account' : 'Sign out',
                            onTap: () => unawaited(widget.accounts.signOut()),
                          ),
                        ],
                      ),
                      if (me != null) ...[
                        const SizedBox(height: 28),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: NomadButton(
                            label: 'Delete account',
                            variant: NomadButtonVariant.destructive,
                            compact: true,
                            onPressed: () => unawaited(_open((_) => DeleteAccountSheet(accounts: widget.accounts))),
                          ),
                        ),
                        const SizedBox(height: 6),
                        NomadText(
                          'Removes your account and everything stored under it from this phone.',
                          spec: NomadTypeTokens.bodyS,
                          color: c.inkTertiary,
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

  List<Widget> _account(BuildContext context, UserAccount me) {
    final accounts = widget.accounts;
    final people = accounts.all.length;
    return [
      IdentityHeader(
        account: me,
        tags: [NomadPill('Since ${MeFormat.month(me.createdAt)}')],
        photo: accounts.photoOf(me.id),
        onPhoto: () => unawaited(
          changeProfilePhoto(
            context,
            hasPhoto: accounts.photoOf(me.id) != null,
            save: (bytes) => accounts.setPhoto(me.id, bytes),
          ),
        ),
      ),
      const SizedBox(height: 16),
      Align(
        alignment: Alignment.centerLeft,
        child: NomadButton.secondary(
          label: 'Edit profile',
          compact: true,
          onPressed: () => unawaited(_open((_) => EditProfileSheet(accounts: accounts))),
        ),
      ),
      NomadSection(
        title: 'Profile',
        children: [
          NomadLinkRow(title: 'Phone', value: me.phone ?? 'Not added', missing: me.phone == null),
          NomadLinkRow(title: 'Home city', value: me.homeCity ?? 'Not added', missing: me.homeCity == null),
          if (me.lastSignInAt case final at?) NomadLinkRow(title: 'Last signed in', value: MeFormat.moment(at)),
        ],
      ),
      if (widget.sync case final sync?) _syncSection(context, me, sync),
      NomadSection(
        title: 'Security',
        children: [
          NomadLinkRow(
            title: 'Password',
            value: 'Change your password',
            onTap: () => unawaited(_open((_) => ChangePasswordSheet(accounts: accounts))),
          ),
          NomadLinkRow(
            title: 'Recovery code',
            value: 'Make a new one',
            onTap: () => unawaited(_open((_) => RecoveryCodeSheet(accounts: accounts))),
          ),
        ],
      ),
      if (me.role == UserRole.admin)
        NomadSection(
          title: 'Admin',
          children: [
            NomadLinkRow(
              title: 'People on this phone',
              value: people == 1 ? 'Only you so far' : '$people accounts · roles and access',
              onTap: () =>
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PeopleScreen(accounts: accounts))),
            ),
          ],
        ),
    ];
  }

  List<Widget> _offline(BuildContext context, NomadSession? session) {
    final c = context.nomadColors;
    return [
      Row(
        children: [
          Avatar(initials: (session?.displayName ?? 'T').characters.first.toUpperCase()),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                NomadText(session?.displayName ?? 'Traveller', spec: NomadTypeTokens.titleL),
                const SizedBox(height: 2),
                NomadText('No account', spec: NomadTypeTokens.bodyM, color: c.inkSecondary),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      NomadText(
        'Everything you add stays on this phone. Create an account to keep your medical details and journey under your own name, protected by a password.',
        spec: NomadTypeTokens.bodyM,
        color: c.inkSecondary,
      ),
    ];
  }
}
