import 'package:flutter/widgets.dart';
import 'package:nomad_core/nomad_core.dart';

import '../demo/demo_journey.dart';
import '../journey/carry_lookup.dart';
import '../journey/timeline_hub.dart';
import '../kit/kit_controller.dart';
import '../plan/plan_store.dart';
import '../sos/emergency_controller.dart';
import 'device_bridge.dart';
import 'location_reader.dart';

DateTime _systemNow() => DateTime.now();

/// Platform services the shell uses. Swap them in tests.
@immutable
class ShellServices {
  const ShellServices({required this.device, required this.location, this.clock = _systemNow});

  static const ShellServices platform = ShellServices(
    device: MethodChannelDeviceBridge(),
    location: GeolocatorLocationReader(),
  );

  final DeviceBridge device;
  final LocationReader location;
  final DateTime Function() clock;
}

/// Shell-internal dependencies, provided above MaterialApp so every route
/// (including the root-level emergency route) can reach them.
class ShellScope extends InheritedWidget {
  const ShellScope({
    super.key,
    required this.services,
    required this.registry,
    required this.emergency,
    required this.timeline,
    required this.carry,
    required this.kit,
    required this.settings,
    required this.plan,
    this.auth,
    this.demo,
    required super.child,
  });

  final ShellServices services;
  final ModuleRegistry registry;
  final EmergencyController emergency;

  /// Every module's timeline entries, merged.
  final TimelineHub timeline;

  /// CarryItems for timeline rows, via each module's CarryProvider.
  final CarryLookup carry;

  /// Kit contents, flights, flash.
  final KitController kit;

  /// Appearance, motion, language; stored on the phone.
  final AppSettings settings;

  /// Stops the traveller added by hand.
  final PlanStore plan;

  /// Null when the app runs without accounts (no sign-in gate).
  final AuthGateway? auth;

  /// Mock journey data (NOMAD_DEMO builds only).
  final DemoJourney? demo;

  static ShellScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<ShellScope>();
    assert(scope != null, 'No ShellScope found. Wrap the app in NomadApp.');
    return scope!;
  }

  @override
  bool updateShouldNotify(ShellScope oldWidget) =>
      services != oldWidget.services ||
      registry != oldWidget.registry ||
      emergency != oldWidget.emergency ||
      timeline != oldWidget.timeline ||
      carry != oldWidget.carry ||
      kit != oldWidget.kit ||
      settings != oldWidget.settings ||
      plan != oldWidget.plan ||
      auth != oldWidget.auth ||
      demo != oldWidget.demo;
}
