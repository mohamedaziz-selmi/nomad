import 'dart:async';

import 'package:flutter/widgets.dart';

import '../icons/nomad_icon.dart';
import '../text/nomad_text.dart';
import '../theme/nomad_theme.dart';
import '../tokens/nomad_tokens.g.dart';
import 'nomad_button.dart';
import 'nomad_card.dart';

/// Loading (handoff §6): skeleton bars in `surface.sunken`, shown only after
/// 300 ms. No spinners on local reads.
class NomadSkeleton extends StatefulWidget {
  const NomadSkeleton({super.key, this.lines = 3});

  final int lines;

  @override
  State<NomadSkeleton> createState() => _NomadSkeletonState();
}

class _NomadSkeletonState extends State<NomadSkeleton> {
  bool _visible = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _visible = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    final c = context.nomadColors;
    return Semantics(
      label: 'Loading',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < widget.lines; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: FractionallySizedBox(
                widthFactor: i == widget.lines - 1 ? 0.6 : 1,
                child: Container(
                  height: 14,
                  decoration: BoxDecoration(color: c.surfaceSunken, borderRadius: BorderRadius.circular(7)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Error (handoff §6): inline card with icon, one sentence, one action.
/// Never a full-screen error for a local failure.
class NomadErrorCard extends StatelessWidget {
  const NomadErrorCard({super.key, required this.message, required this.actionLabel, required this.onAction});

  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return NomadCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NomadIcon(NomadGlyphs.alert, size: 20, color: c.inkSecondary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                NomadText(message, spec: NomadTypeTokens.bodyM),
                const SizedBox(height: 8),
                NomadButton.secondary(label: actionLabel, onPressed: onAction, compact: true),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Empty (handoff §6): title + one sentence + up to two actions. Art only on Journey.
class NomadEmptyState extends StatelessWidget {
  const NomadEmptyState({super.key, required this.title, required this.message, this.actions = const []});

  final String title;
  final String message;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    assert(actions.length <= 2, 'Empty states offer at most two actions');
    final c = context.nomadColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        NomadText(title, spec: NomadTypeTokens.displayS),
        const SizedBox(height: 8),
        NomadText(message, spec: NomadTypeTokens.bodyM, color: c.inkSecondary),
        if (actions.isNotEmpty) ...[const SizedBox(height: 16), Wrap(spacing: 8, runSpacing: 8, children: actions)],
      ],
    );
  }
}
