import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../journey/journey_home.dart';

/// One StatefulShellRoute branch: its route, navigator and scroll controller.
class ShellBranch {
  ShellBranch({required this.id, required this.path, required this.builder, this.destination})
    : navigatorKey = GlobalKey<NavigatorState>(debugLabel: 'branch:$id'),
      scrollController = ScrollController(debugLabel: 'branch:$id');

  final String id;
  final String path;
  final WidgetBuilder builder;

  /// Null for branches without a tab (Me).
  final NavDestination? destination;
  final GlobalKey<NavigatorState> navigatorKey;
  final ScrollController scrollController;

  bool get hasTab => id == ShellBranches.journeyId || destination != null;
}

/// Journey (shell-owned) + the tab modules in the enforced order + Me.
class ShellBranches {
  ShellBranches(ModuleRegistry registry) : branches = _build(registry), pushedModules = registry.pushedModules;

  static const journeyId = 'journey';
  static const profileId = 'profile';

  final List<ShellBranch> branches;
  final List<NomadModule> pushedModules;

  static List<ShellBranch> _build(ModuleRegistry registry) {
    final profileRoot = registry.byId(profileId)?.resolvedRoot;
    return [
      ShellBranch(id: journeyId, path: '/journey', builder: (_) => const JourneyHome()),
      for (final m in registry.tabModules)
        ShellBranch(
          id: m.id,
          path: m.navigation!.routePath,
          builder: m.navigation!.rootBuilder,
          destination: m.navigation,
        ),
      if (profileRoot != null)
        ShellBranch(id: profileId, path: profileRoot.routePath, builder: profileRoot.rootBuilder),
    ];
  }

  int get tabCount => branches.where((b) => b.hasTab).length;
  int indexOf(String id) => branches.indexWhere((b) => b.id == id);
  int get meIndex => indexOf(profileId);

  List<NomadNavItem> navItems(Locale locale) => [
    for (final b in branches.where((b) => b.hasTab))
      if (b.destination case final d?)
        NomadNavItem(label: d.label(locale), shortLabel: d.shortLabel(locale), icon: d.icon, activeIcon: d.activeIcon)
      else
        NomadNavItem(
          label: locale.languageCode == 'fr' ? 'Parcours' : 'Journey',
          shortLabel: locale.languageCode == 'fr' ? 'Parcours' : 'Journey',
          icon: const NomadIcon(NomadGlyphs.journey),
        ),
  ];

  void dispose() {
    for (final b in branches) {
      b.scrollController.dispose();
    }
  }
}

/// IndexedStack of branch navigators. Inactive branches stay alive but are
/// offstage, muted (TickerMode) and out of focus traversal. Each branch has its
/// own PrimaryScrollController so "tap the active tab" can scroll it to the top.
class ShellBranchContainer extends StatelessWidget {
  const ShellBranchContainer({super.key, required this.currentIndex, required this.branches, required this.children});

  final int currentIndex;
  final List<ShellBranch> branches;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return IndexedStack(
      index: currentIndex,
      sizing: StackFit.expand,
      children: [
        for (var i = 0; i < children.length; i++)
          Offstage(
            offstage: i != currentIndex,
            child: TickerMode(
              enabled: i == currentIndex,
              child: ExcludeFocus(
                excluding: i != currentIndex,
                child: PrimaryScrollController(
                  controller: branches[i].scrollController,
                  automaticallyInheritForPlatforms: TargetPlatform.values.toSet(),
                  child: children[i],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
