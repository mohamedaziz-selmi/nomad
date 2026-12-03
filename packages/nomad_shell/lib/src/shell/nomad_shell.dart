import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../assistant/shell_tools.dart';
import '../kit/kit_contents.dart';
import '../kit/kit_controller.dart';
import '../kit/kit_layer.dart';
import '../services/emergency_numbers.dart';
import '../services/location_reader.dart';
import '../services/shell_services.dart';
import '../settings/settings_sheet.dart';
import 'branches.dart';
import 'shell_internals.dart';

/// The app shell (handoff §2, §6 NomadShell): bottom bar, Kit tag, Kit sheet,
/// carry flights and back behaviour around the branch navigators. The SOS key
/// and emergency route live above this, at the app root.
class NomadShell extends StatefulWidget {
  const NomadShell({super.key, required this.navigationShell, required this.branches});

  final StatefulNavigationShell navigationShell;
  final ShellBranches branches;

  @override
  State<NomadShell> createState() => _NomadShellState();
}

class _NomadShellState extends State<NomadShell> with WidgetsBindingObserver implements ShellHost {
  bool _kitOpen = false;
  final Set<Object> _dockOwners = {};
  int _returnFromMe = 0;
  Timer? _tick;
  late ShellScope _scope;

  /// Per-branch "tap the active tab" overrides (Journey scrolls to Now).
  final Map<String, VoidCallback> _reselectHandlers = {};

  /// Journey's "scroll to this item's row and tint it" (reverse flight).
  Future<void> Function(CarryRef ref)? _revealHandler;

  int get _index => widget.navigationShell.currentIndex;
  KitController get _kit => _scope.kit;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope = ShellScope.of(context);
    _attachWake();
  }

  // "Hey Iroh" ----------------------------------------------------------------

  WakeWord? _wake;
  StreamSubscription<void>? _wakeHeard;
  AppLifecycleState _life = AppLifecycleState.resumed;

  /// A context inside [ShellHostScope], for opening the assistant.
  BuildContext? _body;

  void _attachWake() {
    if (_wake != null) return;
    final wake = _scope.registry.modules.map((m) => m.assistant?.wakeWord).nonNulls.firstOrNull;
    if (wake == null) return;
    _wake = wake;
    WidgetsBinding.instance.addObserver(this);
    _scope.emergency.addListener(_syncWake);
    _scope.auth?.session.addListener(_syncWake);
    _wakeHeard = wake.heard.listen((_) {
      final body = _body;
      final assistant = _assistant;
      if (!mounted || assistant == null || body == null || !body.mounted) return;
      assistant.open(body, listen: true);
    });
    _syncWake();
  }

  /// Listens only with the app in front, someone signed in and no emergency
  /// (the wake word checks its own on/off switch).
  void _syncWake() {
    final wake = _wake;
    if (wake == null) return;
    final run =
        _life == AppLifecycleState.resumed &&
        !_scope.emergency.isOpen &&
        (_scope.auth == null || _scope.auth!.session.value != null);
    unawaited(run ? wake.start() : wake.stop());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _life = state;
    _syncWake();
  }

  @override
  void initState() {
    super.initState();
    // The Kit tag leans forward around a carried stop: re-check every 30 s.
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    AppLinks.tab.addListener(_linkedTab);
    WidgetsBinding.instance.addPostFrameCallback((_) => _linkedTab());
  }

  /// A tab asked for from outside the tree (a tapped notification).
  void _linkedTab() {
    final id = AppLinks.tab.value;
    if (id == null || !mounted) return;
    AppLinks.tab.value = null;
    goToTab(id);
  }

  @override
  void dispose() {
    if (_wake != null) {
      WidgetsBinding.instance.removeObserver(this);
      _scope.emergency.removeListener(_syncWake);
      _scope.auth?.session.removeListener(_syncWake);
      unawaited(_wakeHeard?.cancel());
      unawaited(_wake!.stop());
    }
    _tick?.cancel();
    AppLinks.tab.removeListener(_linkedTab);
    super.dispose();
  }

  /// The app's assistant (Care's Uncle Iroh), when someone is signed in.
  AssistantEntry? get _assistant {
    final auth = _scope.auth;
    if (auth != null && auth.session.value == null) return null;
    return _scope.registry.modules.map((m) => m.assistant).nonNulls.firstOrNull;
  }

  // ShellHost ---------------------------------------------------------------

  @override
  void openMe() {
    final me = widget.branches.meIndex;
    if (me < 0) return;
    _kit.completeFlights();
    if (_index != me) _returnFromMe = _index < widget.branches.tabCount ? _index : 0;
    if (_kitOpen) setState(() => _kitOpen = false);
    widget.navigationShell.goBranch(me);
  }

  @override
  void goToTab(String moduleId) {
    final i = widget.branches.indexOf(moduleId);
    if (i >= 0) _select(i);
  }

  @override
  void openModule(String moduleId) {
    for (final module in widget.branches.pushedModules) {
      if (module.id == moduleId) {
        GoRouter.of(context).push(module.root!.routePath);
        return;
      }
    }
  }

  @override
  void setKitDocked(Object owner, bool docked) {
    final changed = docked ? _dockOwners.add(owner) : _dockOwners.remove(owner);
    if (!changed) return;
    // Requests arrive from build/dispose of descendants; rebuild after the frame.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle) {
      if (mounted) setState(() {});
    } else {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void carry(CarryRef ref, {BuildContext? from}) =>
      unawaited(_kit.carry(ref, from: from, motion: NomadMotion.of(context)));

  @override
  void uncarry(CarryRef ref) => _kit.uncarry(ref);

  @override
  bool isCarried(CarryRef ref) => _kit.isShownCarried(ref);

  @override
  Listenable get kit => _kit;

  @override
  void openSettings() => unawaited(showSettingsSheet(context));

  /// The shell's own tools, then each module's (only those that opted in).
  @override
  List<AssistantTool> get assistantTools => [
    ...shellAssistantTools(
      plan: _scope.plan,
      settings: _scope.settings,
      kit: _kit.store,
      lookup: _scope.carry,
      host: () => this,
    ),
    for (final m in _scope.registry.modules) ...m.assistantTools,
  ];

  @override
  String get place => widget.branches.branches[_index].id;

  @override
  JourneySnapshot get journey => deriveJourney(_scope.timeline.value, _scope.services.clock());

  @override
  ({String? network, String? sim, String? countryName, String? emergencyNumber}) get whereabouts {
    final c = _scope.emergency.country;
    // For Care (a medical app): the ambulance's number where services are split.
    final known = switch (EmergencyNumber.resolve(c)) {
      KnownNumber(:final entry, source: NumberSource.network) => (entry.country, entry.number),
      SplitNumbers(:final services, source: NumberSource.network) => (services.country, services.ambulance),
      _ => null,
    };
    return (network: c.network, sim: c.sim, countryName: known?.$1, emergencyNumber: known?.$2);
  }

  @override
  Future<({double latitude, double longitude})?> locate() async {
    final reader = _scope.services.location;
    var access = await reader.access();
    if (access == LocationAccess.denied || access == LocationAccess.unknown) access = await reader.requestPermission();
    if (access != LocationAccess.granted) return null;
    final now = _scope.services.clock();
    // A fresh enough cached fix answers at once; otherwise wait a few seconds for a live one.
    final last = await reader.lastKnown();
    if (last != null && now.difference(last.timestamp) < const Duration(minutes: 2)) {
      return (latitude: last.latitude, longitude: last.longitude);
    }
    try {
      final f = await reader.fixes().first.timeout(const Duration(seconds: 8));
      return (latitude: f.latitude, longitude: f.longitude);
    } on Object {
      return last == null ? null : (latitude: last.latitude, longitude: last.longitude);
    }
  }

  @override
  Future<bool> openMap(String query) => _scope.services.device.openMap(query);

  @override
  void openEmergency() => _scope.emergency.open();

  @override
  bool openPlace(String place) {
    switch (place) {
      case 'me':
        openMe();
      case 'settings':
        openSettings();
      default:
        if (widget.branches.indexOf(place) < 0) return false;
        goToTab(place);
    }
    return true;
  }

  @override
  VoidCallback onEmergency(VoidCallback listener) {
    final emergency = _scope.emergency..addOpenListener(listener);
    return () => emergency.removeOpenListener(listener);
  }

  // Navigation --------------------------------------------------------------

  void _select(int i) {
    // Navigating away mid-flight completes it instantly (handoff §7 P1).
    _kit.completeFlights();
    if (_kitOpen) setState(() => _kitOpen = false);
    if (i == _index) {
      _reselect(i);
    } else {
      widget.navigationShell.goBranch(i);
    }
  }

  /// Tap on the active tab: pop to its root, then scroll to the top
  /// (Journey: to Now, handoff §2.2).
  void _reselect(int i) {
    final branch = widget.branches.branches[i];
    final nav = branch.navigatorKey.currentState;
    if (nav != null && nav.canPop()) {
      nav.popUntil((r) => r.isFirst);
      return;
    }
    final handler = _reselectHandlers[branch.id];
    if (handler != null) {
      handler();
      return;
    }
    final motion = context.nomadMotion;
    for (final p in branch.scrollController.positions.toList()) {
      if (motion.reduced) {
        p.jumpTo(p.minScrollExtent);
      } else {
        unawaited(p.animateTo(p.minScrollExtent, duration: motion.driftMedium, curve: motion.driftCurve));
      }
    }
  }

  /// "↳ on your line" (handoff §7 P1 reverse): the Kit closes (Pack 340), the
  /// line scrolls to the row (Drift 450), the token flies from the tag back to
  /// the row's "In kit" mark, and the row tints for 2.8 s.
  Future<void> _reveal(CarryRef ref) async {
    final motion = NomadMotion.of(context);
    setState(() => _kitOpen = false);
    if (_index != 0) widget.navigationShell.goBranch(0);
    await Future<void>.delayed(motion.packMedium);
    if (!mounted) return;
    await _revealHandler?.call(ref);
    if (mounted) _kit.flyBack(ref, motion: motion);
  }

  /// Back at the shell level: Kit first, then from Me to the tab you came
  /// from, then from any other tab to Journey. On Journey, back leaves the app.
  ///
  /// Routes above the shell (emergency, sheets, dialogs) and pushed screens
  /// inside a tab pop first: go_router pops the deepest navigator that can.
  /// This runs only when that falls through to the shell route.
  ///
  /// Implemented with PopScope (not BackButtonListener) so Android's predictive
  /// back knows the app handles it; otherwise Android 16 closes the app.
  bool get _interceptsBack => _kitOpen || _index != 0;

  void _onPopBlocked(bool didPop, Object? _) {
    if (didPop) return;
    if (_kitOpen) {
      setState(() => _kitOpen = false);
    } else if (_index == widget.branches.meIndex) {
      widget.navigationShell.goBranch(_returnFromMe);
    } else if (_index != 0) {
      widget.navigationShell.goBranch(0);
    }
  }

  void _toggleKit() => setState(() => _kitOpen = !_kitOpen);

  /// Kit leans forward (handoff §2.3): from 30 min before a stop with a carried
  /// item until 15 min after it starts, the tag shows that item.
  (CarryRef, TimelineEntry)? _leaning(DateTime now) {
    for (final e in _scope.timeline.value) {
      final ref = e.carryRef, s = e.start;
      if (ref == null || s == null || e.status == TimelineStatus.cancelled) continue;
      if (!_kit.isShownCarried(ref)) continue;
      if (now.isAfter(s.subtract(const Duration(minutes: 30))) && now.isBefore(s.add(const Duration(minutes: 15)))) {
        return (ref, e);
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;
    final layout = NomadLayout.of(context);
    final docked = layout.largeText || _dockOwners.isNotEmpty;
    final tabCount = widget.branches.tabCount;
    final showTag = !keyboardUp && !docked;
    final assistant = _assistant;
    final showAssistant = assistant != null && !keyboardUp && !_kitOpen;
    // Content scrolls under the Kit tag and the assistant's button: reserve room for the taller.
    final reserve = math.max(
      showTag ? NomadSizeTokens.kitTagH + 8 : 0.0,
      showAssistant ? _AssistantButton.size + 16 : 0.0,
    );

    return ShellHostScope(
      host: this,
      child: ShellInternals(
        openKit: () => setState(() => _kitOpen = true),
        setReselect: (id, handler) => handler == null ? _reselectHandlers.remove(id) : _reselectHandlers[id] = handler,
        setReveal: (handler) => _revealHandler = handler,
        child: PopScope<Object?>(
          canPop: !_interceptsBack,
          onPopInvokedWithResult: _onPopBlocked,
          child: Scaffold(
            resizeToAvoidBottomInset: true,
            body: Builder(
              builder: (context) {
                _body = context;
                final mq = MediaQuery.of(context);
                return Stack(
                  children: [
                    // Content scrolls under the Kit tag: reserve its height at the bottom.
                    Positioned.fill(
                      child: MediaQuery(
                        data: mq.copyWith(padding: mq.padding.copyWith(bottom: mq.padding.bottom + reserve)),
                        child: widget.navigationShell,
                      ),
                    ),
                    Positioned.fill(
                      child: ListenableBuilder(
                        listenable: _kit,
                        builder: (context, _) => KitLayer(
                          open: _kitOpen,
                          count: _kit.store.length,
                          bottomReserve: showTag ? NomadSizeTokens.kitTagH : 0,
                          onClose: () => setState(() => _kitOpen = false),
                          onOpenMe: openMe,
                          body: KitContents(
                            kit: _kit,
                            entries: _scope.timeline.value,
                            now: _scope.services.clock(),
                            onReveal: (ref) => unawaited(_reveal(ref)),
                            bottomReserve: showTag ? NomadSizeTokens.kitTagH : 0,
                          ),
                        ),
                      ),
                    ),
                    if (showAssistant)
                      Positioned(
                        right: 12,
                        bottom: 8,
                        // Re-read when the phone's country is known or changes, and on the shell's 30 s tick.
                        child: ListenableBuilder(
                          listenable: _scope.emergency,
                          builder: (context, _) => _AssistantButton(
                            entry: assistant,
                            attention: assistant.attention?.call(this) ?? false,
                            onOpen: ({bool listen = false}) => assistant.open(context, listen: listen),
                          ),
                        ),
                      ),
                    if (showTag)
                      Positioned(
                        left: 12,
                        bottom: 0,
                        child: ListenableBuilder(
                          listenable: Listenable.merge([_kit, _kit.lookup, _scope.timeline]),
                          builder: (context, _) {
                            final lean = _leaning(_scope.services.clock());
                            final item = lean == null ? null : _kit.lookup.itemFor(lean.$1);
                            final (mode, message) = _kitOpen
                                ? (KitTagMode.open, null)
                                : _kit.flash != null
                                ? (KitTagMode.flash, _kit.flash)
                                : item != null
                                ? (KitTagMode.lean, '${item.tokenLabel} · Show')
                                : (KitTagMode.rest, null);
                            return KitTag(
                              key: _kit.tagKey,
                              count: _kit.displayCount,
                              mode: mode,
                              message: message,
                              bump: _kit.bump,
                              onTap: mode == KitTagMode.lean
                                  ? () => _kit.lookup.providerFor(lean!.$1)?.show(context, lean.$1)
                                  : _toggleKit,
                            );
                          },
                        ),
                      ),
                  ],
                );
              },
            ),
            // Keyboard up → bar and Kit tag hide (Android convention); SOS stays.
            bottomNavigationBar: keyboardUp
                ? null
                : ListenableBuilder(
                    listenable: _kit,
                    builder: (context, _) => NomadNavBar(
                      items: widget.branches.navItems(Localizations.localeOf(context)),
                      selectedIndex: _index < tabCount ? _index : null,
                      onSelected: _select,
                      leading: docked
                          ? KitDockedSlot(key: _kit.tagKey, count: _kit.displayCount, open: _kitOpen, onTap: _toggleKit)
                          : null,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// The assistant's key, bottom-right (the Kit tag is bottom-left): tap to
/// open, long-press to open listening. Never on the emergency screen (that
/// route covers the shell) or the sign-in screens (outside the shell).
class _AssistantButton extends StatelessWidget {
  const _AssistantButton({required this.entry, required this.onOpen, this.attention = false});

  static const size = 56.0;

  final AssistantEntry entry;
  final void Function({bool listen}) onOpen;

  /// He has something for the person (a trip tomorrow, a new country): a dot.
  final bool attention;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final avatar = entry.avatar;
    return Semantics(
      button: true,
      label: attention ? 'Ask ${entry.name}. He has something for you' : 'Ask ${entry.name}',
      hint: 'Long-press to talk',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onOpen,
        onLongPress: () => onOpen(listen: true),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: c.surfaceCard,
            border: Border.all(color: c.accentMeadow, width: 2),
            boxShadow: c.elevationLift.isEmpty
                ? [BoxShadow(color: c.scrim, blurRadius: 12, offset: const Offset(0, 4))]
                : c.elevationLift,
            image: avatar == null ? null : DecorationImage(image: avatar, fit: BoxFit.cover),
          ),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              if (avatar == null) Center(child: NomadIcon(NomadGlyphs.message, color: c.inkPrimary)),
              if (attention)
                Positioned(
                  top: -2,
                  right: -2,
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      color: c.accentMeadow,
                      shape: BoxShape.circle,
                      border: Border.all(color: c.surfaceGround, width: 2.5),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
