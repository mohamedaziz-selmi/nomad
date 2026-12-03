import 'dart:async';

import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../data/care_models.dart';
import 'iroh_art.dart';
import 'iroh_widgets.dart';

/// Screens Iroh opens for things done with the whole screen: never shown in an
/// emergency (the SOS key removes them at once, like Iroh himself).
abstract class _Guided extends StatefulWidget {
  const _Guided({super.key});
}

abstract class _GuidedState<T extends _Guided> extends State<T> {
  VoidCallback? _stop;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _stop?.call();
    _stop = ShellHost.maybeOf(context)?.onEmergency(() {
      final route = ModalRoute.of(context);
      if (mounted && route != null && route.isActive) Navigator.of(context).removeRoute(route);
    });
  }

  @override
  void dispose() {
    _stop?.call();
    super.dispose();
  }

  Widget frame({required IrohArt art, required List<Widget> children}) {
    final c = context.nomadColors;
    final l = NomadLayout.of(context);
    final h = MediaQuery.sizeOf(context).height;
    return DockKit(
      child: Material(
        color: c.surfaceGround,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: l.largeText || h < 640
                  ? SizedBox(height: MediaQuery.paddingOf(context).top + 8)
                  : IrohStage(
                      art: art,
                      height: h * 0.36,
                      backLabel: 'Iroh',
                      onBack: () => unawaited(Navigator.of(context).maybePop()),
                    ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                l.screenMargin,
                4,
                l.screenMargin,
                40 + MediaQuery.paddingOf(context).bottom,
              ),
              sliver: SliverList.list(children: children),
            ),
          ],
        ),
      ),
    );
  }
}

/// Four slow breaths with Iroh.
class BreathingPage extends _Guided {
  const BreathingPage({super.key, this.speak, this.warm});

  /// Says a line in Iroh's voice (null: silent).
  final void Function(String line)? speak;

  /// Fetches lines ahead, so each is said on the beat.
  final void Function(List<String> lines)? warm;

  @override
  State<BreathingPage> createState() => _BreathingPageState();
}

class _BreathingPageState extends _GuidedState<BreathingPage> {
  bool _done = false;

  @override
  Widget build(BuildContext context) => frame(
    art: IrohArt.meditate,
    children: [
      NomadText(
        _done
            ? 'Good. Your breath is slower now.'
            : 'Breathe with me. In through the nose, out slowly through the mouth.',
        spec: NomadTypeTokens.titleL.withSize(20),
      ),
      BreathingGuide(speak: widget.speak, warm: widget.warm, onDone: () => setState(() => _done = true)),
      const SizedBox(height: 24),
      NomadButton(
        label: _done ? 'Back to Iroh' : 'I feel calmer',
        expand: true,
        onPressed: () => unawaited(Navigator.of(context).maybePop()),
      ),
    ],
  );
}

/// A care plan, one step at a time, in large type.
class PlanWalkthroughPage extends _Guided {
  const PlanWalkthroughPage({super.key, required this.plan});

  final CarePlan plan;

  @override
  State<PlanWalkthroughPage> createState() => _PlanWalkthroughPageState();
}

class _PlanWalkthroughPageState extends _GuidedState<PlanWalkthroughPage> {
  int _i = 0;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final p = widget.plan;
    final done = _i >= p.steps.length;
    return frame(
      art: IrohArt.talking(Theme.of(context).brightness),
      children: [
        NomadText(p.title, spec: NomadTypeTokens.labelKicker, color: c.inkTertiary),
        const SizedBox(height: 8),
        if (done) ...[
          NomadText(
            'You did every step. If you are not better, do not wait for me: press the red SOS key at the top.',
            spec: NomadTypeTokens.titleL.withSize(20),
          ),
          const SizedBox(height: 24),
          NomadButton(
            label: 'Back to Iroh',
            expand: true,
            onPressed: () => unawaited(Navigator.of(context).maybePop()),
          ),
        ] else ...[
          if (_i == 0 && p.situation != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: NomadText(p.situation!, spec: NomadTypeTokens.bodyM, color: c.inkSecondary),
            ),
          if (!p.reviewed)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: NomadNotice('This plan has not been reviewed yet. Read each step with care.', problem: true),
            ),
          NomadText('Step ${_i + 1} of ${p.steps.length}', spec: NomadTypeTokens.titleL.withSize(20)),
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: NomadCard(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
              child: NomadText(p.steps[_i], spec: NomadTypeTokens.displayS),
            ),
          ),
          const SizedBox(height: 20),
          NomadButton(
            label: _i == p.steps.length - 1 ? 'Done' : 'Done. Next step',
            expand: true,
            onPressed: () => setState(() => _i++),
          ),
          if (_i > 0) ...[
            const SizedBox(height: 8),
            NomadButton.secondary(label: 'Back a step', expand: true, onPressed: () => setState(() => _i--)),
          ],
        ],
      ],
    );
  }
}
