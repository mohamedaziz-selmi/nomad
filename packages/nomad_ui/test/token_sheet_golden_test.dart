@Tags(['golden'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'support/fonts.dart';

/// Golden of the token sheet (Phase 0 checklist). Goldens are platform-sensitive
/// (font rasterisation): regenerate on the CI platform with
/// `flutter test --update-goldens --tags golden`. CI runs them on Linux only.
void main() {
  setUpAll(loadNomadFonts);

  for (final mode in ['dark', 'light']) {
    testWidgets('token sheet · $mode', (tester) async {
      tester.view
        ..physicalSize = const Size(430, 1320)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: mode == 'dark' ? NomadTheme.dark() : NomadTheme.light(),
          home: const TokenSheet(),
        ),
      );
      await expectLater(find.byType(TokenSheet), matchesGoldenFile('goldens/token_sheet_$mode.png'));
    });
  }
}

class TokenSheet extends StatelessWidget {
  const TokenSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final swatches = <(String, Color)>[
      ('surface.ground', c.surfaceGround),
      ('surface.raised', c.surfaceRaised),
      ('surface.card', c.surfaceCard),
      ('surface.sunken', c.surfaceSunken),
      ('ink.primary', c.inkPrimary),
      ('ink.secondary', c.inkSecondary),
      ('ink.tertiary', c.inkTertiary),
      ('accent.meadow', c.accentMeadow),
      ('accent.arrow', c.accentArrow),
      ('accent.now', c.accentNow),
      ('signal.sos', c.signalSos),
      ('action.primary', c.actionPrimaryBg),
    ];
    final styles = <(String, NomadTypeSpec)>[
      ('display.l', NomadTypeTokens.displayL),
      ('display.m', NomadTypeTokens.displayM),
      ('display.s', NomadTypeTokens.displayS),
      ('title.l', NomadTypeTokens.titleL),
      ('title.m', NomadTypeTokens.titleM),
      ('body.m', NomadTypeTokens.bodyM),
      ('body.s', NomadTypeTokens.bodyS),
      ('label.m', NomadTypeTokens.labelM),
      ('mono.m', NomadTypeTokens.monoM),
      ('label.kicker', NomadTypeTokens.labelKicker),
      ('label.micro', NomadTypeTokens.labelMicro),
    ];
    return Material(
      color: c.surfaceGround,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            NomadText('NOMAD tokens $nomadTokensVersion', spec: NomadTypeTokens.labelKicker, color: c.inkTertiary),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (name, color) in swatches)
                  SizedBox(
                    width: 90,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          height: 40,
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: c.lineHairline),
                          ),
                        ),
                        const SizedBox(height: 4),
                        NomadText(name, spec: NomadTypeTokens.labelMicro, color: c.inkSecondary),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            for (final (name, spec) in styles)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: NomadText('$name · Lisbon · Porto 14:12', spec: spec, maxLines: 1),
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                NomadButton(label: 'Primary', onPressed: () {}),
                NomadButton.secondary(label: 'Secondary', onPressed: () {}),
                NomadButton.ghost(label: 'Ghost', onPressed: () {}),
                const NomadButton(label: 'Disabled', onPressed: null),
              ],
            ),
            const SizedBox(height: 12),
            const Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                StatusBadge(kind: StatusBadgeKind.cancelled, label: 'Cancelled'),
                StatusBadge(kind: StatusBadgeKind.overlap, label: 'Overlaps 1 h'),
                StatusBadge(kind: StatusBadgeKind.referenceOnly, label: 'Reference only'),
              ],
            ),
            const SizedBox(height: 12),
            const Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                KitToken(label: 'Dinner', referenceCode: 'RM-2231'),
                KitToken(label: 'Alfama tour', referenceCode: 'EV-0716', variant: KitTokenVariant.hollow),
                KitToken(label: 'Dinner', referenceCode: 'RM-2231', variant: KitTokenVariant.flying),
              ],
            ),
            const SizedBox(height: 12),
            const NomadCard(child: Text('Card')),
          ],
        ),
      ),
    );
  }
}
