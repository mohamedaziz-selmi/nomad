import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';

/// Placeholder root; the owning team replaces it.
class GroupsHome extends StatelessWidget {
  const GroupsHome({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = NomadLayout.of(context).screenMargin;
    return Material(
      color: c.surfaceGround,
      child: CustomScrollView(
        slivers: [
          const NomadSliverAppBar(kicker: 'Guides & travel groups', title: 'Groups'),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(m, 16, m, 24),
            sliver: SliverToBoxAdapter(
              child: NomadOutlineCard(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    NomadText(
                      'Owned by the groups team',
                      spec: NomadTypeTokens.labelMicro,
                      color: c.inkTertiary,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    NomadText(
                      'Their screens, untouched.',
                      spec: NomadTypeTokens.bodyM,
                      color: c.inkSecondary,
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
