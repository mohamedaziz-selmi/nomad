import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../journey/journey.dart';
import 'assistant.dart';
import 'carry.dart';

/// What modules may ask of the shell, without importing nomad_shell.
abstract interface class ShellHost {
  /// Opens Me (`/me`).
  void openMe();

  /// Switches to a tab module's root, e.g. `goToTab('bookings')`.
  void goToTab(String moduleId);

  /// Opens a registered non-tab module over the current tab, e.g.
  /// `openModule('feedback')`.
  void openModule(String moduleId);

  /// Docks or undocks the Kit tag for [owner] (see [DockKit]).
  void setKitDocked(Object owner, bool docked);

  /// Carry an item into the Kit (handoff §7 P1). Pass the Carry button's
  /// [from] context: the token flies from it to the Kit tag. Repeated calls
  /// while it's carried or in flight do nothing.
  void carry(CarryRef ref, {BuildContext? from});

  /// Take an item out of the Kit.
  void uncarry(CarryRef ref);

  /// Shown as carried: false while its token is still flying, so the origin
  /// button morphs to "In kit" when the token lands.
  bool isCarried(CarryRef ref);

  /// Notifies when the Kit changes (rebuild Carry buttons).
  Listenable get kit;

  /// App settings (appearance, motion, language, account). Opened from Me.
  void openSettings();

  /// Called the moment the SOS key opens the emergency screen, before its
  /// first frame. An assistant (Care's Iroh) tears itself down here with no
  /// exit animation: emergency never shows it (handoff §3.3). Returns a
  /// function that stops listening.
  VoidCallback onEmergency(VoidCallback listener);

  /// Every tool the assistant may use: the shell's own (Journey, Kit,
  /// settings, getting around) plus those modules registered.
  List<AssistantTool> get assistantTools;

  /// Where the person is: the tab in front (`journey`, `me`, or a module id
  /// such as `care`). Read by the assistant to fit what he says.
  String get place;

  /// The journey the Journey tab is about right now (derived, never stored).
  JourneySnapshot get journey;

  /// Where the phone is: its mobile network's country and its SIM's (ISO
  /// alpha-2), and, when the network country is known, its English name and
  /// emergency number. No location, no network request. Nulls when unknown.
  ({String? network, String? sim, String? countryName, String? emergencyNumber}) get whereabouts;

  /// Opens a tab or screen the shell owns: `journey`, `me`, `settings`, or a
  /// module id. Returns false if there's no such place.
  bool openPlace(String place);

  /// Where the phone is now, for something the person is recording (Care's
  /// incident record). Asks for location access if it hasn't been answered;
  /// null when refused, switched off, or no fix within a few seconds.
  /// Read on this phone only; never sent anywhere by the shell.
  Future<({double latitude, double longitude})?> locate();

  /// Opens the phone's maps app on a search around where the person is
  /// ("hospital", "pharmacy"). False when no maps app answered.
  Future<bool> openMap(String query);

  /// Opens the emergency screen, as the SOS key does.
  void openEmergency();

  static ShellHost? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ShellHostScope>()?.host;

  static ShellHost of(BuildContext context) {
    final host = maybeOf(context);
    assert(host != null, 'No ShellHost above this context. Is the screen inside NomadShell?');
    return host!;
  }
}

class ShellHostScope extends InheritedWidget {
  const ShellHostScope({super.key, required this.host, required super.child});

  final ShellHost host;

  @override
  bool updateShouldNotify(ShellHostScope oldWidget) => host != oldWidget.host;
}

/// `dockKit()` (handoff §2.3): while this widget is on screen in the active tab,
/// the Kit tag merges flat into the bar (0 extra height). Wrap dense lists in it.
///
/// Inactive tabs are kept alive with tickers muted, so this follows TickerMode to
/// release the request when its tab is not showing.
class DockKit extends StatefulWidget {
  const DockKit({super.key, required this.child});

  final Widget child;

  @override
  State<DockKit> createState() => _DockKitState();
}

class _DockKitState extends State<DockKit> {
  ValueListenable<TickerModeData>? _active;
  ShellHost? _host;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _active?.removeListener(_sync);
    _active = TickerMode.getValuesNotifier(context);
    _active!.addListener(_sync);
    final host = ShellHost.maybeOf(context);
    if (host != _host) {
      _host?.setKitDocked(this, false);
      _host = host;
    }
    _sync();
  }

  void _sync() => _host?.setKitDocked(this, _active?.value.enabled ?? true);

  @override
  void dispose() {
    _active?.removeListener(_sync);
    _host?.setKitDocked(this, false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
