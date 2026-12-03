import 'package:flutter/material.dart';

import '../theme/nomad_theme.dart';
import '../tokens/nomad_tokens.g.dart';

/// Highest point any sheet may reach: screen − (status bar + 64 dp).
/// Keeps the SOS key clear (handoff §3.2, §6).
double nomadSheetMaxHeight(BuildContext context) {
  final mq = MediaQuery.of(context);
  return mq.size.height - (mq.padding.top + 64);
}

/// Module BottomSheet (`NomadSheet`): full-bottom, over the nav bar, with scrim.
///
/// Detents: content-fit (default) or max ([expand]). Pack medium spring entry,
/// drag to dismiss, back closes. The Kit sheet is shell-owned and opens above the
/// bar instead; it reuses [NomadSheetFrame].
Future<T?> showNomadSheet<T>({required BuildContext context, required WidgetBuilder builder, bool expand = false}) {
  final c = context.nomadColors;
  final motion = context.nomadMotion;
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: false,
    showDragHandle: false,
    // The frame paints the background itself, from the live theme (see LiveNomadTheme).
    backgroundColor: const Color(0x00000000),
    barrierColor: c.scrim,
    elevation: 0,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(NomadRadiusTokens.sheet)),
    ),
    clipBehavior: Clip.antiAlias,
    constraints: BoxConstraints(maxHeight: nomadSheetMaxHeight(context)),
    sheetAnimationStyle: AnimationStyle(
      duration: motion.packMedium,
      reverseDuration: motion.reduced ? Duration.zero : motion.driftShort,
      curve: motion.packCurve,
      reverseCurve: Curves.easeInCubic,
    ),
    builder: (context) => NomadSheetFrame(expand: expand, child: builder(context)),
  );
}

/// Grabber + safe-area/keyboard padding shared by every NOMAD sheet.
class NomadSheetFrame extends StatelessWidget {
  const NomadSheetFrame({super.key, required this.child, this.expand = false});

  final Widget child;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    return LiveNomadTheme(
      child: Builder(
        builder: (context) {
          final mq = MediaQuery.of(context);
          final body = Padding(
            padding: EdgeInsets.only(bottom: mq.viewInsets.bottom > 0 ? mq.viewInsets.bottom : mq.padding.bottom),
            child: child,
          );
          return Material(
            color: context.nomadColors.surfaceSheet,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(NomadRadiusTokens.sheet)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const NomadSheetGrabber(),
                if (expand) Expanded(child: body) else Flexible(child: body),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 40 × 4 grabber.
class NomadSheetGrabber extends StatelessWidget {
  const NomadSheetGrabber({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 4),
      child: Center(
        child: Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: context.nomadColors.inkTertiary.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }
}
