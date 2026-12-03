import 'package:flutter/widgets.dart';
import 'package:nomad_core/nomad_core.dart';

/// Shell-only hooks for shell-owned screens (Journey). Not part of the module
/// contract: modules use [ShellHost].
class ShellInternals extends InheritedWidget {
  const ShellInternals({
    super.key,
    required this.openKit,
    required this.setReselect,
    required this.setReveal,
    required super.child,
  });

  final VoidCallback openKit;

  /// Replace "tap the active tab → scroll to top" for a branch (Journey scrolls to Now).
  final void Function(String branchId, VoidCallback? handler) setReselect;

  /// Journey registers how to bring a carried item's row into view (reverse flight).
  final void Function(Future<void> Function(CarryRef ref)? handler) setReveal;

  static ShellInternals? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<ShellInternals>();

  @override
  bool updateShouldNotify(ShellInternals oldWidget) => false;
}
