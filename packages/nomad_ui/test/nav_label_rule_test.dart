import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'support/fonts.dart';

void main() {
  setUpAll(loadNomadFonts);

  // 360 dp bar: (360 − 16) / 5 tabs.
  const compactTab = 68.8;

  NavLabelFit fit(String label, String short, double tab, [double scale = 1]) =>
      fitNavLabel(label: label, shortLabel: short, tabWidth: tab, textScaler: TextScaler.linear(scale));

  test('English labels fit at 12 sp on a 360 dp phone', () {
    for (final l in ['Journey', 'Bookings', 'Events', 'Groups', 'Care']) {
      expect(fit(l, l, compactTab), NavLabelFit(l, 12), reason: l);
    }
  });

  test('a label too wide at 12 sp shrinks to 10.5 sp before switching label', () {
    // Find a width where the label fits at 10.5 but not at 12.
    const label = 'Réservations';
    final at12 = _width(label, 12);
    final at105 = _width(label, 10.5);
    final tab = (at12 + at105) / 2 + 8;
    expect(fit(label, 'Réserv.', tab), const NavLabelFit(label, 10.5));
  });

  test('falls back to shortLabel, then ellipsis', () {
    const label = 'Réservations';
    final tab = _width('Réserv.', 10.5) + 8 + 1;
    expect(fit(label, 'Réserv.', tab), const NavLabelFit('Réserv.', 10.5));
    expect(fit(label, 'Réserv.', 30), const NavLabelFit('Réserv.', 10.5, ellipsis: true));
  });

  test('text scale is clamped at 1.15× when measuring', () {
    const label = 'Bookings';
    final tab = _width(label, 12) * 1.15 + 8 + 0.5;
    expect(fit(label, label, tab, 2.0), const NavLabelFit(label, 12));
  });

  test('French prototype labels never overflow a 360 dp tab', () {
    for (final (l, s) in [
      ('Parcours', 'Parcours'),
      ('Réservations', 'Réserv.'),
      ('Événements', 'Événements'),
      ('Groupes', 'Groupes'),
      ('Soins', 'Soins'),
    ]) {
      final r = fit(l, s, compactTab);
      expect(_width(r.text, r.fontSize) <= compactTab - 8 || r.ellipsis, isTrue, reason: '$l → $r');
    }
  });
}

double _width(String text, double size) {
  final tp = TextPainter(
    text: TextSpan(text: text, style: NomadTypography.styleFor(NomadTypeTokens.labelNav.withSize(size), active: true)),
    textDirection: TextDirection.ltr,
  )..layout();
  final w = tp.width;
  tp.dispose();
  return w;
}
