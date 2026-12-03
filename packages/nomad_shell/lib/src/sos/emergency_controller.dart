import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../services/device_bridge.dart';

/// Owns the SOS → Emergency flow (handoff §3).
///
/// * Caches the phone's network/SIM country (refreshed on start and on resume)
///   so the Emergency screen can show the right number in its first frame.
/// * Hides the SOS key while the emergency route is up.
/// * Dismisses the keyboard on open and gives focus back on close, so a form
///   underneath returns exactly as it was.
/// * Notifies open-listeners synchronously (the assistant tears itself down
///   with no exit animation; emergency never shows Iroh).
class EmergencyController extends ChangeNotifier with WidgetsBindingObserver {
  EmergencyController({required this.device});

  static const String path = '/emergency';

  final DeviceBridge device;
  GoRouter? _router;

  bool _open = false;
  PhoneCountry _country = PhoneCountry.unknown;
  FocusNode? _focusBeforeOpen;
  final Set<VoidCallback> _openListeners = {};
  bool _started = false;

  bool get isOpen => _open;
  PhoneCountry get country => _country;

  void attach(GoRouter router) => _router = router;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    unawaited(refreshCountry());
  }

  Future<void> refreshCountry() async {
    final c = await device.phoneCountry();
    if (c.network != _country.network || c.sim != _country.sim) {
      _country = c;
      notifyListeners();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refreshCountry());
  }

  /// Called right before emergency opens, synchronously. Keep it instant.
  void addOpenListener(VoidCallback listener) => _openListeners.add(listener);
  void removeOpenListener(VoidCallback listener) => _openListeners.remove(listener);

  /// SOS key tap. One tap → emergency route, no transition, heavy haptic once.
  void open() {
    if (_open) return;
    final focus = FocusManager.instance.primaryFocus;
    _focusBeforeOpen = focus != null && focus.context != null ? focus : null;
    focus?.unfocus();
    NomadHaptics.sos();
    _open = true;
    for (final l in List.of(_openListeners)) {
      l();
    }
    notifyListeners();
    unawaited(_router?.push<void>(path));
    unawaited(refreshCountry());
  }

  /// Emergency screen mounted (also when reached by deep link).
  void screenMounted() {
    if (_open) return;
    _afterFrame(() {
      _open = true;
      notifyListeners();
    });
  }

  /// Emergency screen gone: show the key again and restore the previous focus.
  void screenUnmounted() {
    _afterFrame(() {
      _open = false;
      notifyListeners();
      final node = _focusBeforeOpen;
      _focusBeforeOpen = null;
      if (node != null && node.context != null && node.canRequestFocus) node.requestFocus();
    });
  }

  // Widget lifecycle calls arrive while the tree is locked; act after the frame.
  void _afterFrame(VoidCallback fn) {
    SchedulerBinding.instance.addPostFrameCallback((_) => fn());
    SchedulerBinding.instance.scheduleFrame();
  }

  @override
  void dispose() {
    if (_started) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
