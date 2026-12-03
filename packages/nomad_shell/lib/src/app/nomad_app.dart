import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../auth/auth_screens.dart';
import '../demo/demo_journey.dart';
import '../emergency/emergency_screen.dart';
import '../journey/carry_lookup.dart';
import '../journey/timeline_hub.dart';
import '../kit/kit_controller.dart';
import '../plan/plan_store.dart';
import '../services/shell_services.dart';
import '../shell/branches.dart';
import '../shell/nomad_shell.dart';
import '../sos/emergency_controller.dart';
import '../sos/sos_key.dart';

/// The whole app around the modules: theme, router, shell, SOS key, emergency.
/// nomad_app only constructs this with the module list.
class NomadApp extends StatefulWidget {
  const NomadApp({
    super.key,
    required this.modules,
    this.services = ShellServices.platform,
    this.storage,
    this.travelData,
    this.auth,
    this.themeMode,
    this.locale,
    this.reduceMotion = false,
    this.demo,
  });

  final List<NomadModule> modules;
  final ShellServices services;

  /// Preloaded key–value store (`NomadDatabase.keyValue`). In-memory if null.
  final KeyValueStore? storage;

  /// Preloaded booking/planning data store. If omitted, uses an in-memory store.
  final TravelDataStore? travelData;

  /// Accounts. Null = no sign-in gate.
  final AuthGateway? auth;

  /// Forces a theme / locale (QA). Null = the user's setting.
  final ThemeMode? themeMode;
  final Locale? locale;

  /// In-app reduced-motion setting (OR-ed with the OS setting).
  final bool reduceMotion;

  /// Mock journey data. Defaults to one in NOMAD_DEMO builds, none otherwise.
  final DemoJourney? demo;

  @override
  State<NomadApp> createState() => _NomadAppState();
}

class _NomadAppState extends State<NomadApp> {
  late final ModuleRegistry _registry = ModuleRegistry(widget.modules);
  late final ShellBranches _branches = ShellBranches(_registry);
  final GlobalKey<NavigatorState> _rootKey = GlobalKey<NavigatorState>(debugLabel: 'root');
  late final EmergencyController _emergency = EmergencyController(device: widget.services.device);
  late final GoRouter _router = buildNomadRouter(
    branches: _branches,
    rootNavigatorKey: _rootKey,
    auth: widget.auth,
    settings: _settings,
  );
  late final DemoJourney? _demo = widget.demo ?? (NomadDemo.enabled ? DemoJourney(clock: widget.services.clock) : null);
  late final PlanStore _plan = PlanStore(_kv);
  late final TimelineHub _timeline = TimelineHub(
    sources: [_plan, for (final m in _registry.modules) ?m.timelineSource, ?_demo],
    clock: widget.services.clock,
  );
  late final KeyValueStore _kv = widget.storage ?? MemoryKeyValueStore();
  late final TravelDataStore _travelData = widget.travelData ?? TravelDataStore();
  late final AppSettings _settings = AppSettings(_kv)..addListener(_syncThemeMode);

  /// Effective theme mode, published so open sheets re-theme live.
  late final ValueNotifier<ThemeMode> _themeMode = ValueNotifier(widget.themeMode ?? _settings.themeMode);
  void _syncThemeMode() => _themeMode.value = widget.themeMode ?? _settings.themeMode;
  late final CarryStore _carryStore = CarryStore(_kv);
  late final KitController _kit = KitController(
    store: _carryStore,
    lookup: _carry,
    overlay: () => _rootKey.currentState?.overlay,
  );
  late final CarryLookup _carry = CarryLookup({
    for (final m in _registry.modules) m.id: ?m.carryProvider,
    DemoJourney.moduleId: ?_demo,
  });

  @override
  void initState() {
    super.initState();
    NomadFonts.registerLicenses();
    _emergency
      ..attach(_router)
      ..start();
    _timeline.start();
    // Anyone who has had a session has seen enough: sign-out goes to sign-in, not the welcome pages.
    widget.auth?.session.addListener(_markOnboarded);
    _markOnboarded();
    // The Journey plan and the Kit are per person.
    widget.auth?.session.addListener(_followOwner);
    _followOwner();
    // A deleted account takes its records with it, in every module.
    if (widget.auth case final AccountEvents events) {
      _deletions = events.deletedAccounts.listen(_eraseUser);
    }
    if (_demo == null) {
      // A real build never shows demo leftovers (e.g. installed over the demo APK).
      for (final ref in _carryStore.refs.where((r) => r.moduleId == DemoJourney.moduleId).toList()) {
        _carryStore.remove(ref);
      }
    } else if (_carryStore.length == 0) {
      for (final ref in DemoJourney.seedCarried) {
        _carryStore.add(ref);
      }
    }
  }

  StreamSubscription<String>? _deletions;

  void _followOwner() {
    final auth = widget.auth;
    if (auth == null) return;
    final id = auth.session.value?.userId;
    _plan.switchOwner(id);
    _carryStore.switchOwner(id);
  }

  Future<void> _eraseUser(String userId) async {
    await PlanStore.erase(_kv, userId);
    await CarryStore.erase(_kv, userId);
    for (final m in _registry.modules) {
      try {
        await m.eraseUserData?.call(userId);
      } catch (e) {
        debugPrint('NOMAD: ${m.id} could not erase $userId ($e)');
      }
    }
  }

  void _markOnboarded() {
    if (widget.auth?.session.value != null) _settings.onboarded = true;
  }

  @override
  void dispose() {
    widget.auth?.session.removeListener(_markOnboarded);
    widget.auth?.session.removeListener(_followOwner);
    unawaited(_deletions?.cancel());
    _router.dispose();
    _emergency.dispose();
    _timeline.dispose();
    _kit.dispose();
    _plan.dispose();
    _carryStore.dispose();
    _settings.dispose();
    _themeMode.dispose();
    _carry.dispose();
    _travelData.dispose();
    if (widget.demo == null) _demo?.dispose();
    _branches.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TravelDataScope(
      store: _travelData,
      child: ShellScope(
        services: widget.services,
        registry: _registry,
        emergency: _emergency,
        timeline: _timeline,
        carry: _carry,
        kit: _kit,
        settings: _settings,
        plan: _plan,
        auth: widget.auth,
        demo: _demo,
        child: NomadThemeModeScope(
          mode: _themeMode,
          child: ListenableBuilder(
            listenable: _settings,
            builder: (context, _) => ReducedMotion(
              enabled: widget.reduceMotion || _settings.reduceMotion,
              child: MaterialApp.router(
                title: 'NOMAD',
                debugShowCheckedModeBanner: false,
                theme: NomadTheme.light(),
                darkTheme: NomadTheme.dark(),
                themeMode: widget.themeMode ?? _settings.themeMode,
                // Dark/light switch is instant (handoff §4).
                themeAnimationDuration: Duration.zero,
                locale: widget.locale ?? _settings.locale,
                supportedLocales: const [Locale('en'), Locale('fr')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                routerConfig: _router,
                builder: (context, child) => SosLayer(controller: _emergency, child: child ?? const SizedBox.shrink()),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// go_router configuration: one StatefulShellRoute (each tab keeps its stack),
/// the root-level emergency route (no transition, never gated), and — when
/// [auth] is set — the welcome / sign-in flow in front of everything else.
GoRouter buildNomadRouter({
  required ShellBranches branches,
  required GlobalKey<NavigatorState> rootNavigatorKey,
  AuthGateway? auth,
  AppSettings? settings,
  String initialLocation = '/journey',
}) {
  String? redirect(BuildContext context, GoRouterState state) {
    final path = state.uri.path;
    if (path == '/') return '/journey';
    // Emergency is reachable before sign-in, always.
    if (path == EmergencyController.path) return null;
    final onAuth = AuthRoutes.all.contains(path);
    if (auth == null) return onAuth ? '/journey' : null;
    final signedIn = auth.session.value != null;
    if (!signedIn && !onAuth) return settings?.onboarded == true ? AuthRoutes.signIn : AuthRoutes.welcome;
    if (signedIn && onAuth) return '/journey';
    return null;
  }

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: initialLocation,
    refreshListenable: auth?.session,
    redirect: redirect,
    routes: [
      StatefulShellRoute(
        navigatorContainerBuilder: (context, navigationShell, children) => ShellBranchContainer(
          currentIndex: navigationShell.currentIndex,
          branches: branches.branches,
          children: children,
        ),
        builder: (context, state, navigationShell) => NomadShell(navigationShell: navigationShell, branches: branches),
        branches: [
          for (final b in branches.branches)
            StatefulShellBranch(
              navigatorKey: b.navigatorKey,
              routes: [GoRoute(path: b.path, builder: (context, state) => b.builder(context))],
            ),
        ],
      ),
      GoRoute(
        path: EmergencyController.path,
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => const NoTransitionPage<void>(child: EmergencyScreen()),
      ),
      for (final module in branches.pushedModules)
        GoRoute(
          path: module.root!.routePath,
          parentNavigatorKey: rootNavigatorKey,
          builder: (context, state) => module.root!.rootBuilder(context),
        ),
      for (final (path, screen) in [
        (AuthRoutes.welcome, const WelcomeScreen()),
        (AuthRoutes.signIn, const SignInScreen()),
        (AuthRoutes.signUp, const SignUpScreen()),
        (AuthRoutes.forgot, const ForgotPasswordScreen()),
      ])
        GoRoute(
          path: path,
          parentNavigatorKey: rootNavigatorKey,
          pageBuilder: (context, state) => _authPage(state, screen),
        ),
    ],
  );
}

/// Drift: fade + 6 % slide (280 ms). Reduced motion: a cut.
Page<void> _authPage(GoRouterState state, Widget child) => CustomTransitionPage<void>(
  key: state.pageKey,
  child: child,
  transitionDuration: NomadMotionTokens.driftShort,
  reverseTransitionDuration: NomadMotionTokens.driftShort,
  transitionsBuilder: (context, animation, secondaryAnimation, child) {
    final motion = NomadMotion.of(context);
    if (motion.reduced) return child;
    final a = CurvedAnimation(parent: animation, curve: motion.driftCurve);
    return FadeTransition(
      opacity: a,
      child: SlideTransition(
        position: Tween(begin: const Offset(0.06, 0), end: Offset.zero).animate(a),
        child: child,
      ),
    );
  },
);
