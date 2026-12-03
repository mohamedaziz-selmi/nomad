import 'package:flutter/widgets.dart';

import '../text/nomad_text.dart';
import '../theme/nomad_theme.dart';
import '../tokens/nomad_tokens.g.dart';

enum StatusBadgeKind { cancelled, overlap, referenceOnly }

/// StatusBadge (handoff §6): `mono.micro`, radius 6, padding 4/7.
/// Accent colours never carry meaning alone; the text always says it.
class StatusBadge extends StatelessWidget {
  const StatusBadge({super.key, required this.kind, required this.label});

  final StatusBadgeKind kind;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final (bg, fg) = switch (kind) {
      StatusBadgeKind.cancelled => (c.badgeCancelBg, c.signalSos),
      StatusBadgeKind.overlap => (c.badgeOverlapBg, c.accentNow),
      StatusBadgeKind.referenceOnly => (c.actionSecondaryBg, c.inkSecondary),
    };
    return DecoratedBox(
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 7),
        child: NomadText(label, spec: NomadTypeTokens.labelMicro, color: fg),
      ),
    );
  }
}
