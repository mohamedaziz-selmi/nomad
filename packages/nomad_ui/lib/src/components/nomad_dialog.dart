import 'package:flutter/material.dart';

import '../text/nomad_text.dart';
import '../theme/nomad_theme.dart';
import '../tokens/nomad_tokens.g.dart';
import 'nomad_button.dart';

/// Dialog (handoff §6): max width 340, radius 24, `surface.card`, title `title.l`,
/// body `body.m`, actions right-aligned (secondary, primary). Pack medium entry
/// (scale 0.96 → 1 + fade). Never used inside emergency.
Future<T?> showNomadDialog<T>({
  required BuildContext context,
  required String title,
  required String body,
  required String primaryLabel,
  required VoidCallback onPrimary,
  String? secondaryLabel,
  VoidCallback? onSecondary,
}) {
  final motion = context.nomadMotion;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: context.nomadColors.scrim,
    transitionDuration: motion.packMedium,
    pageBuilder: (context, _, _) => _NomadDialog(
      title: title,
      body: body,
      primaryLabel: primaryLabel,
      onPrimary: onPrimary,
      secondaryLabel: secondaryLabel,
      onSecondary: onSecondary,
    ),
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(parent: animation, curve: motion.packCurve, reverseCurve: Curves.easeIn);
      return FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: ScaleTransition(scale: Tween(begin: 0.96, end: 1.0).animate(curved), child: child),
      );
    },
  );
}

class _NomadDialog extends StatelessWidget {
  const _NomadDialog({
    required this.title,
    required this.body,
    required this.primaryLabel,
    required this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
  });

  final String title;
  final String body;
  final String primaryLabel;
  final VoidCallback onPrimary;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: Material(
              color: c.surfaceCard,
              borderRadius: BorderRadius.circular(24),
              clipBehavior: Clip.antiAlias,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 24, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Semantics(header: true, child: NomadText(title, spec: NomadTypeTokens.titleL)),
                    const SizedBox(height: 10),
                    NomadText(body, spec: NomadTypeTokens.bodyM, color: c.inkSecondary),
                    const SizedBox(height: 20),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        if (secondaryLabel != null)
                          NomadButton.secondary(
                            label: secondaryLabel!,
                            onPressed: () {
                              Navigator.of(context).pop();
                              onSecondary?.call();
                            },
                          ),
                        NomadButton(
                          label: primaryLabel,
                          onPressed: () {
                            Navigator.of(context).pop();
                            onPrimary();
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
