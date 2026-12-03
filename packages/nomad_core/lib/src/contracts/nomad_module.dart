import 'package:flutter/widgets.dart';

import 'assistant.dart';
import 'carry.dart';
import 'emergency.dart';
import 'timeline.dart';

/// A string resolved for the current locale (labels are per-locale).
typedef LocalizedString = String Function(Locale locale);

/// The one thing each module registers (handoff §9.1).
@immutable
class NomadModule {
  const NomadModule({
    required this.id,
    this.navigation,
    this.root,
    this.timelineSource,
    this.carryProvider,
    this.emergencyProvider,
    this.eraseUserData,
    this.assistantTools = const [],
    this.assistant,
  }) : assert(
         navigation == null || root == null,
         'A tab module declares its root through NavDestination; `root` is for modules without a tab.',
       );

  /// `bookings`, `events`, `groups`, `care`, `profile`.
  final String id;

  /// Bottom bar destination. Null for `profile` (opened from the avatar chip).
  final NavDestination? navigation;

  /// Root screen for a module without a tab (`profile` → `/me`).
  /// Contract addition: §9.1 gives profile no NavDestination but still needs a route.
  final ModuleRoot? root;

  final TimelineSource? timelineSource;
  final CarryProvider? carryProvider;

  /// `care`: contact, medical card, plan. `bookings`: where you're staying.
  final EmergencyInfoProvider? emergencyProvider;

  /// Called after an account is deleted on this phone: remove every record
  /// stored under that user id. Contract addition (accounts aren't in §9.1).
  final Future<void> Function(String userId)? eraseUserData;

  /// What the assistant may do in this module. Empty (the default): the
  /// assistant can't see or touch it. Contract addition.
  final List<AssistantTool> assistantTools;

  /// The app's assistant, if this module provides it (Care: Uncle Iroh).
  final AssistantEntry? assistant;

  /// The module's root route, whether or not it has a tab.
  ModuleRoot? get resolvedRoot => navigation?.root ?? root;
}

/// A module's root route: path + builder. Sub-screens are pushed on the
/// branch's own navigator (`Navigator.of(context).push`), so the bar, Kit tag and
/// SOS key stay in place and each tab keeps its stack.
@immutable
class ModuleRoot {
  const ModuleRoot({required this.routePath, required this.rootBuilder});

  /// e.g. `/bookings`.
  final String routePath;
  final WidgetBuilder rootBuilder;
}

/// A bottom bar destination (handoff §9.1).
@immutable
class NavDestination {
  const NavDestination({
    required this.label,
    required this.shortLabel,
    required this.icon,
    required this.routePath,
    required this.rootBuilder,
    required this.order,
    this.activeIcon,
  });

  /// Full label (always used for semantics).
  final LocalizedString label;

  /// ≤ 10 characters per locale; used when the full label can't fit.
  final LocalizedString shortLabel;

  /// Outline icon on the 24 grid, 1.8 stroke. The bar sets colour and size
  /// through IconTheme, so use an icon widget that reads it (e.g. NomadIcon).
  final Widget icon;
  final Widget? activeIcon;

  final String routePath;
  final WidgetBuilder rootBuilder;

  /// Declared order. The shell enforces its fixed navigation order regardless;
  /// this only documents intent.
  final int order;

  ModuleRoot get root => ModuleRoot(routePath: routePath, rootBuilder: rootBuilder);
}
