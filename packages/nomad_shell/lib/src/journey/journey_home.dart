import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../demo/demo_journey.dart';
import '../plan/stop_editor.dart';
import '../services/shell_services.dart';
import '../shell/shell_internals.dart';
import 'hero_region.dart';
import 'journey_format.dart';
import 'timeline_model.dart';
import 'timeline_view.dart';

/// Journey (home, tab 1) — handoff §8. One scroll: HeroRegion (scrolls away,
/// no parallax) → title block → the line or the state's empty view.
///
/// State is derived from local dates on every build (and every 30 s), so it
/// moves through preparing → travelling → completed by itself.
class JourneyHome extends StatefulWidget {
  const JourneyHome({super.key});

  @override
  State<JourneyHome> createState() => _JourneyHomeState();
}

class _JourneyHomeState extends State<JourneyHome> with WidgetsBindingObserver {
  late ShellScope _scope;
  late TravelDataStore _travelData;
  bool _init = false;
  Timer? _tick;
  String? _focusId;
  final GlobalKey _nowKey = GlobalKey(debugLabel: 'now');
  bool _anchored = false;

  /// Content has scrolled under the status bar (past the hero, if any).
  final ValueNotifier<bool> _underStatusBar = ValueNotifier(false);

  /// Now compass: where Now went when it left the screen (null = on screen).
  final ValueNotifier<AxisDirection?> _compass = ValueNotifier(null);
  ShellInternals? _internals;

  /// Row tinted after "↳ on your line" (2.8 s).
  String? _highlight;
  Timer? _highlightTimer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _internals = ShellInternals.maybeOf(context);
    _internals?.setReselect('journey', _scrollToNow);
    _internals?.setReveal(_reveal);
    if (_init) return;
    _init = true;
    _scope = ShellScope.of(context);
    _travelData = TravelDataScope.of(context)..addListener(_onTravelData);
    _scope.timeline.addListener(_onData);
    WidgetsBinding.instance.addObserver(this);
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _internals?.setReselect('journey', null);
    _internals?.setReveal(null);
    _highlightTimer?.cancel();
    _scope.timeline.removeListener(_onData);
    _travelData.removeListener(_onTravelData);
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _underStatusBar.dispose();
    _compass.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Derived state changes on resume (handoff §7 P3).
    if (state == AppLifecycleState.resumed && mounted) {
      _scope.timeline.refresh();
      setState(() {});
    }
  }

  void _onData() {
    _scope.carry.invalidate();
    if (mounted) setState(() {});
  }

  void _onTravelData() {
    if (mounted) setState(() {});
  }

  /// Tap the active Journey tab → scroll to Now, not to the top (handoff §2.2).
  void _scrollToNow() {
    final ctx = _nowKey.currentContext;
    final motion = NomadMotion.of(context);
    if (ctx != null) {
      unawaited(Scrollable.ensureVisible(ctx, alignment: 0.4, duration: motion.driftMedium, curve: motion.driftCurve));
      return;
    }
    final controller = PrimaryScrollController.maybeOf(context);
    if (controller != null && controller.hasClients) {
      unawaited(controller.animateTo(0, duration: motion.driftMedium, curve: motion.driftCurve));
    }
  }

  bool _compassQueued = false;

  /// Scroll notifications arrive before the new layout: measure after the frame.
  void _queueCompass() {
    if (_compassQueued) return;
    _compassQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _compassQueued = false;
      if (mounted) _updateCompass();
    });
  }

  /// Now compass (handoff §7 later): Now above or below the visible area?
  void _updateCompass() {
    final now = _nowKey.currentContext?.findRenderObject();
    final self = context.findRenderObject();
    if (now is! RenderBox || self is! RenderBox || !now.attached || !now.hasSize) {
      _compass.value = null;
      return;
    }
    final mq = MediaQuery.of(context);
    final top = now.localToGlobal(Offset.zero, ancestor: self).dy;
    final bottom = top + now.size.height;
    _compass.value = bottom < mq.padding.top + 8
        ? AxisDirection.up
        : top > self.size.height - mq.padding.bottom - 8
        ? AxisDirection.down
        : null;
  }

  /// Reverse flight: bring the carried item's row into view and tint it.
  Future<void> _reveal(CarryRef ref) async {
    final entry = _scope.timeline.value.where((e) => e.carryRef == ref).firstOrNull;
    if (entry == null || !mounted) return;
    final motion = NomadMotion.of(context);
    final ctx = _scope.kit.markKey(ref).currentContext;
    if (ctx != null) {
      await Scrollable.ensureVisible(ctx, alignment: 0.4, duration: motion.driftMedium, curve: motion.driftCurve);
    }
    if (!mounted) return;
    setState(() => _highlight = entry.id);
    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(milliseconds: 2800), () {
      if (mounted) setState(() => _highlight = null);
    });
  }

  /// First open while travelling: Now about 40 % down the screen.
  void _anchorOnce() {
    if (_anchored) return;
    _anchored = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _nowKey.currentContext;
      if (ctx != null && mounted) unawaited(Scrollable.ensureVisible(ctx, alignment: 0.4));
    });
  }

  /// Your own stops open their editor; everything else opens its module.
  void _open(String route) {
    final own = _scope.plan.byLink(route);
    if (own != null) {
      unawaited(showStopEditor(context, existing: own));
    } else if (route.startsWith('/')) {
      GoRouter.of(context).go(route);
    }
  }

  void _addStop() => unawaited(showStopEditor(context));

  /// Under the line: add more stops to the journey.
  Widget _addStopButton(NomadLayout layout) => Padding(
    padding: EdgeInsets.fromLTRB(layout.pathColumn, 4, layout.screenMargin, 0),
    child: Align(
      alignment: Alignment.centerLeft,
      child: NomadButton.secondary(label: 'Add a stop', compact: true, onPressed: _addStop),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final layout = NomadLayout.of(context);
    final mq = MediaQuery.of(context);
    final host = ShellHost.maybeOf(context);
    final now = _scope.services.clock();
    final hub = _scope.timeline;
    final snap = deriveJourney(hub.value, now);
    // Nothing on the line (and the art is allowed, handoff §4): a full-screen
    // stage — the art fills the top, the words sit at the bottom.
    final empty =
        hub.ready && {JourneyState.none, JourneyState.firstLaunch, JourneyState.completed}.contains(snap.state);
    final heroH = layout.heroHeight;
    final brightness = Theme.of(context).brightness;
    final demo = _scope.demo;
    final art = HeroRegion.artFor(snap.state, brightness);

    final name = _scope.auth?.session.value?.displayName.trim() ?? '';
    final chip = MeChip(
      onArt: heroH > 0,
      initial: name.isEmpty ? null : name.characters.first.toUpperCase(),
      onTap: () => host?.openMe(),
    );
    final chipOnArt = Positioned(left: layout.screenMargin, top: mq.padding.top + 4, child: chip);

    Widget titleBlock(double top) {
      final (kicker, title) = _titles(snap, now);
      return Padding(
        padding: EdgeInsets.fromLTRB(layout.pathColumn, top, layout.screenMargin, 0),
        child: GestureDetector(
          onLongPress: demo == null ? null : () => showDemoControls(context, demo),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (demo != null) ...[
                // Mock data must never pass for real data.
                const StatusBadge(kind: StatusBadgeKind.referenceOnly, label: 'Demo data · long-press the title'),
                const SizedBox(height: 8),
              ],
              NomadText(kicker, spec: NomadTypeTokens.labelKicker, color: c.inkTertiary),
              const SizedBox(height: 6),
              Semantics(
                header: true,
                child: NomadText(title, spec: layout.largeText ? NomadTypeTokens.displayM : NomadTypeTokens.displayL),
              ),
            ],
          ),
        ),
      );
    }

    final List<Widget> slivers;
    if (empty && heroH > 0) {
      slivers = [
        SliverLayoutBuilder(
          builder: (context, constraints) {
            final viewport = constraints.viewportMainAxisExtent;
            // The art takes ~62 % of the screen and lets go over its lower half;
            // the words and actions rest at the bottom, above the Kit tag.
            final artH = viewport * 0.62;
            return SliverToBoxAdapter(
              child: SizedBox(
                height: viewport,
                child: Stack(
                  children: [
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: artH,
                      child: HeroRegion(art: art, height: artH, fade: artH * 0.5, overlay: chipOnArt),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: mq.padding.bottom + 16,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [titleBlock(0), _body(snap, now, layout, host)],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        _tripPlansSliver(layout, host),
      ];
    } else {
      slivers = [
        if (heroH > 0)
          SliverToBoxAdapter(
            child: HeroRegion(art: art, height: heroH, overlay: chipOnArt),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(layout.screenMargin, mq.padding.top + 4, layout.sosReserveWidth, 0),
            sliver: SliverToBoxAdapter(
              child: Align(alignment: Alignment.centerLeft, child: chip),
            ),
          ),
        if (!hub.ready)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(layout.pathColumn, 24, layout.screenMargin, 0),
            sliver: const SliverToBoxAdapter(child: NomadSkeleton(lines: 4)),
          )
        else ...[
          SliverToBoxAdapter(child: titleBlock(heroH > 0 ? 4 : 28)),
          SliverToBoxAdapter(child: _body(snap, now, layout, host)),
        ],
        _tripPlansSliver(layout, host),
        SliverToBoxAdapter(child: SizedBox(height: 24 + mq.padding.bottom)),
      ];
    }

    if (snap.state == JourneyState.travelling && hub.ready) _anchorOnce();

    final motion = NomadMotion.of(context);
    final themeStyle = brightness == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark;
    // Once the hero has scrolled away, a ground-coloured band keeps the status
    // bar legible over the line (the art itself has its own top scrim).
    final threshold = heroH > 0 ? heroH - mq.padding.top - 8 : 0.0;
    return Material(
      color: c.surfaceGround,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.depth == 0) {
            _underStatusBar.value = n.metrics.pixels > threshold;
            if (snap.state == JourneyState.travelling) _queueCompass();
          }
          return false;
        },
        child: Stack(
          children: [
            CustomScrollView(primary: true, slivers: slivers),
            if (snap.state == JourneyState.travelling)
              ValueListenableBuilder<AxisDirection?>(
                valueListenable: _compass,
                builder: (context, dir, _) => _NowCompass(
                  direction: dir,
                  left: layout.pathColumn / 2 - 22,
                  top: mq.padding.top + 8,
                  bottom: mq.padding.bottom + 8,
                  onTap: _scrollToNow,
                ),
              ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: mq.padding.top,
              child: ValueListenableBuilder<bool>(
                valueListenable: _underStatusBar,
                builder: (context, under, _) => AnnotatedRegion<SystemUiOverlayStyle>(
                  value: under || heroH == 0 ? themeStyle : SystemUiOverlayStyle.light,
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: under ? 1 : 0,
                      duration: motion.reduced ? Duration.zero : motion.driftShort,
                      child: ColoredBox(color: c.surfaceGround.withValues(alpha: 0.94)),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tripPlansSliver(NomadLayout layout, ShellHost? host) {
    final c = context.nomadColors;
    final today = JourneyFormat.dayOf(DateTime.now());
    // Trips still ahead (soonest first), then past ones (latest first).
    final plans = [..._travelData.tripPlans]
      ..sort((a, b) {
        final aPast = a.endDate.isBefore(today);
        final bPast = b.endDate.isBefore(today);
        if (aPast != bPast) return aPast ? 1 : -1;
        return aPast ? b.startDate.compareTo(a.startDate) : a.startDate.compareTo(b.startDate);
      });
    final open = host == null ? null : () => host.goToTab('bookings');
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(layout.pathColumn, 28, layout.screenMargin, 8),
      sliver: SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: NomadText('MY TRIP PLANS', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
                ),
                if (plans.length > 3)
                  NomadText('${plans.length} trips', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
              ],
            ),
            const SizedBox(height: 10),
            if (plans.isEmpty)
              NomadOutlineCard(
                child: NomadText(
                  'Your saved trip plans will appear here.',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkSecondary,
                ),
              )
            else
              for (final trip in plans.take(3))
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _TripPlanCard(trip: trip, today: today, onTap: open),
                ),
            const SizedBox(height: 2),
            Align(
              alignment: Alignment.centerLeft,
              child: NomadButton.secondary(
                label: plans.length > 3 ? 'See all trip plans' : 'Manage trip plans',
                compact: true,
                onPressed: open,
              ),
            ),
          ],
        ),
      ),
    );
  }

  (String, String) _titles(JourneySnapshot snap, DateTime now) {
    final places = snap.places;
    switch (snap.state) {
      case JourneyState.travelling:
        final current = snap.entries.lastWhere(
          (e) => !e.start!.isAfter(now) && e.place != null && e.status != TimelineStatus.cancelled,
          orElse: () => snap.entries.firstWhere((e) => e.place != null, orElse: () => snap.entries.first),
        );
        return (
          [JourneyFormat.day(now), if (places.isNotEmpty) places.join(' – '), 'Day ${snap.dayNumber(now)}'].join(' · '),
          current.place ?? 'Today',
        );
      case JourneyState.preparing:
        final start = snap.start!;
        final where = places.isEmpty ? 'Your journey' : places.first;
        return (
          'Starts ${JourneyFormat.day(start)} · ${JourneyFormat.time(start)}',
          '$where in ${JourneyFormat.duration(start.difference(now))}.',
        );
      case JourneyState.completed:
        return ('Journey complete · ${JourneyFormat.range(snap.start!, snap.lastDay!)}', 'Welcome back.');
      case JourneyState.none:
        final next = snap.upcoming.firstOrNull;
        if (next != null) {
          final start = next.start!;
          final where = snap.upcoming.map((e) => e.place).nonNulls.firstOrNull ?? next.title;
          final days = JourneyFormat.daysBetween(now, start);
          return ('Next journey · ${JourneyFormat.day(start)}', '$where in ${days == 1 ? '1 day' : '$days days'}.');
        }
        return ('No active journey', 'Between journeys.');
      case JourneyState.firstLaunch:
        return ('Welcome to NOMAD', 'Nothing planned yet.');
    }
  }

  Widget _body(JourneySnapshot snap, DateTime now, NomadLayout layout, ShellHost? host) {
    final c = context.nomadColors;
    Widget pad(Widget child) =>
        Padding(padding: EdgeInsets.fromLTRB(layout.pathColumn, 12, layout.screenMargin, 0), child: child);
    Widget sentence(String s) => NomadText(s, spec: NomadTypeTokens.bodyM, color: c.inkSecondary);

    switch (snap.state) {
      case JourneyState.travelling:
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TimelineView(
                rows: TimelineModel.travelling(snap, now, focusId: _focusId),
                now: now,
                carry: _scope.carry,
                nowKey: _nowKey,
                highlight: _highlight,
                onFocus: (id) => setState(() => _focusId = id),
                onOpen: _open,
              ),
              _addStopButton(layout),
            ],
          ),
        );
      case JourneyState.preparing:
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              pad(sentence('Here is the first day. Carry tickets and bookings into your kit before you leave.')),
              const SizedBox(height: 12),
              TimelineView(
                rows: TimelineModel.firstDay(snap),
                now: now,
                carry: _scope.carry,
                onFocus: (_) {},
                onOpen: _open,
              ),
              _addStopButton(layout),
            ],
          ),
        );
      case JourneyState.completed:
        final places = snap.places;
        return pad(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              sentence('Your journey is filed with its tickets and notes, on this phone.'),
              const SizedBox(height: 16),
              KitToken(
                label: places.isEmpty ? 'Journey' : places.join(' – '),
                referenceCode: JourneyFormat.range(snap.start!, snap.lastDay!),
                variant: KitTokenVariant.journey,
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  NomadButton(label: 'Plan the next one', onPressed: _addStop),
                  NomadButton.secondary(label: 'Open in Me', onPressed: () => host?.openMe()),
                ],
              ),
            ],
          ),
        );
      case JourneyState.none:
        final next = snap.upcoming.firstOrNull;
        return pad(
          _emptyBody(
            next != null
                ? 'First up: ${next.title}, ${JourneyFormat.day(next.start!)}. '
                      'The line opens two days before you leave.'
                : 'Your kit keeps your passport and medical card between trips. '
                      'The line comes back when a record has a date.',
            [
              NomadButton(label: 'Plan a journey', onPressed: _addStop),
              NomadButton.secondary(label: 'Add a booking', onPressed: () => host?.goToTab('bookings')),
            ],
          ),
        );
      case JourneyState.firstLaunch:
        return pad(
          _emptyBody('Add a booking or an event and your journey appears here as a line you can follow offline.', [
            NomadButton(label: 'Plan a journey', onPressed: _addStop),
            NomadButton.secondary(label: 'Pack your kit', onPressed: () => _internals?.openKit()),
          ]),
        );
    }
  }

  /// Empty (handoff §6): the title is already in the title block; one sentence, ≤ 2 actions.
  Widget _emptyBody(String sentence, List<Widget> actions) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      NomadText(sentence, spec: NomadTypeTokens.bodyM, color: context.nomadColors.inkSecondary),
      const SizedBox(height: 16),
      Wrap(spacing: 8, runSpacing: 8, children: actions),
    ],
  );
}

/// Avatar chip (opens Me). On the hero art it sits on a dark scrim pill.
class MeChip extends StatelessWidget {
  const MeChip({super.key, required this.onTap, this.initial, this.onArt = false});

  final VoidCallback onTap;
  final String? initial;
  final bool onArt;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final ink = onArt ? NomadColors.dark.inkPrimary : c.inkPrimary;
    return Semantics(
      button: true,
      label: 'Me: profile, companions and documents',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Center(
            widthFactor: 1,
            child: Container(
              height: 40,
              padding: const EdgeInsets.fromLTRB(4, 0, 14, 0),
              decoration: BoxDecoration(
                color: onArt ? c.scrim : c.actionSecondaryBg,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: onArt ? NomadColors.light.surfaceCard : c.surfaceCard,
                      shape: BoxShape.circle,
                    ),
                    child: initial == null
                        ? NomadIcon(NomadGlyphs.person, size: 18, color: NomadColors.light.inkPrimary)
                        : NomadText(initial!, spec: NomadTypeTokens.titleM, color: NomadColors.light.inkPrimary),
                  ),
                  const SizedBox(width: 8),
                  NomadText('Me', spec: NomadTypeTokens.labelM.withSize(13).copyWith(maxScale: 1.15), color: ink),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Aang's arrow docked at the edge, pointing to Now (rotation 350 ms, Drift).
class _NowCompass extends StatelessWidget {
  const _NowCompass({
    required this.direction,
    required this.left,
    required this.top,
    required this.bottom,
    required this.onTap,
  });

  final AxisDirection? direction;
  final double left;
  final double top;
  final double bottom;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final motion = NomadMotion.of(context);
    final up = direction == AxisDirection.up;
    final visible = direction != null;
    return Positioned.fill(
      // Hidden means hidden for screen readers too.
      child: ExcludeSemantics(
        excluding: !visible,
        child: IgnorePointer(
          ignoring: !visible,
          child: Padding(
            padding: EdgeInsets.only(left: left, top: top, bottom: bottom),
            child: AnimatedAlign(
              alignment: up ? Alignment.topLeft : Alignment.bottomLeft,
              duration: motion.reduced ? Duration.zero : const Duration(milliseconds: 350),
              curve: motion.driftCurve,
              child: AnimatedOpacity(
                opacity: visible ? 1 : 0,
                duration: motion.reduced ? Duration.zero : motion.fade,
                child: Semantics(
                  button: true,
                  label: 'Back to Now',
                  excludeSemantics: true,
                  child: GestureDetector(
                    onTap: onTap,
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: c.surfaceRaised,
                        shape: BoxShape.circle,
                        border: Border.all(color: c.accentNow, width: 1.5),
                        boxShadow: c.elevationLift.isEmpty ? null : c.elevationLift,
                      ),
                      child: AnimatedRotation(
                        // The glyph points down; turn it to point up when Now is above.
                        turns: up ? 0.5 : 0,
                        duration: motion.reduced ? Duration.zero : const Duration(milliseconds: 350),
                        curve: motion.driftCurve,
                        child: Center(
                          child: NomadIcon(NomadGlyphs.journey, size: 20, color: c.accentNow, strokeWidth: 2.2),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A trip plan on the Journey: its photo with status and length on top, then
/// the title, route, dates, travelers and how soon it starts.
class _TripPlanCard extends StatelessWidget {
  const _TripPlanCard({required this.trip, required this.today, this.onTap});

  final TripPlan trip;
  final DateTime today;
  final VoidCallback? onTap;

  static const _photoHeight = 132.0;

  bool get _cancelled => trip.status == TripPlanStatus.cancelled;
  bool get _past => JourneyFormat.dayOf(trip.endDate).isBefore(today);

  String get _when {
    if (_cancelled) return 'Cancelled';
    if (_past) return 'Completed';
    final start = JourneyFormat.dayOf(trip.startDate);
    if (!start.isAfter(today)) return 'Happening now';
    final days = JourneyFormat.daysBetween(today, start);
    return days == 1 ? 'Starts tomorrow' : 'Starts in $days days';
  }

  String get _status => switch (trip.status) {
    TripPlanStatus.draft => 'Draft',
    TripPlanStatus.planned => 'Planned',
    TripPlanStatus.inProgress => 'In progress',
    TripPlanStatus.completed => 'Completed',
    TripPlanStatus.cancelled => 'Cancelled',
  };

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final days = trip.durationDays;
    final when = _when;
    final whenColor = _cancelled ? c.signalSos : (_past ? c.inkTertiary : c.accentMeadow);
    return Semantics(
      button: onTap != null,
      label:
          '${trip.title}, ${trip.departureCity} to ${trip.destination}, '
          '${JourneyFormat.range(trip.startDate, trip.endDate)}, $_status, $when',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: NomadCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(NomadRadiusTokens.card)),
                child: SizedBox(
                  height: _photoHeight,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      NomadTravelPhoto(
                        photo: NomadTravelPhoto.forDestination(trip.destination),
                        file: trip.photoPath,
                        height: _photoHeight,
                        width: double.infinity,
                        radius: 0,
                      ),
                      // Keeps the pills legible on bright photos.
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.center,
                            colors: [Color(0x59000000), Color(0x00000000)],
                          ),
                        ),
                      ),
                      Positioned(
                        left: 10,
                        top: 10,
                        child: _PhotoPill(label: _status, color: _cancelled ? c.signalSos : null),
                      ),
                      Positioned(right: 10, top: 10, child: _PhotoPill(label: days == 1 ? '1 day' : '$days days')),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    NomadText(trip.title, spec: NomadTypeTokens.titleM, maxLines: 1),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Flexible(
                          child: NomadText(
                            trip.departureCity,
                            spec: NomadTypeTokens.bodyS,
                            color: c.inkSecondary,
                            maxLines: 1,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: NomadText('→', spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
                        ),
                        Flexible(child: NomadText(trip.destination, spec: NomadTypeTokens.bodyS, maxLines: 1)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Divider(height: 1, thickness: 1, color: c.lineHairline),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        _Fact(glyph: NomadGlyphs.bookings, text: JourneyFormat.range(trip.startDate, trip.endDate)),
                        const SizedBox(width: 14),
                        _Fact(glyph: NomadGlyphs.person, text: '${trip.numberOfTravelers}'),
                        const SizedBox(width: 10),
                        Expanded(
                          child: NomadText(
                            when,
                            spec: NomadTypeTokens.labelMicro,
                            color: whenColor,
                            maxLines: 1,
                            textAlign: TextAlign.end,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small label over a trip photo.
class _PhotoPill extends StatelessWidget {
  const _PhotoPill({required this.label, this.color});

  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return DecoratedBox(
      decoration: BoxDecoration(color: c.surfaceCard.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(999)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 9),
        child: NomadText(label, spec: NomadTypeTokens.labelMicro, color: color ?? c.inkPrimary),
      ),
    );
  }
}

/// An icon and a short value: the dates, the number of travelers.
class _Fact extends StatelessWidget {
  const _Fact({required this.glyph, required this.text});

  final NomadGlyph glyph;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        NomadIcon(glyph, size: 15, color: c.inkTertiary),
        const SizedBox(width: 5),
        NomadText(text, spec: NomadTypeTokens.bodyS, color: c.inkSecondary, maxLines: 1),
      ],
    );
  }
}
