import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'support/fonts.dart';

void main() {
  setUpAll(loadNomadFonts);
  final today = DateTime(2026, 10, 10);

  Future<void> pump(WidgetTester tester, Widget child) async {
    tester.view
      ..physicalSize = const Size(360 * 3, 760 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.dark(),
        home: Scaffold(body: child),
      ),
    );
  }

  testWidgets('range: first tap starts, second ends, earlier tap restarts', (tester) async {
    DateTime? s, e;
    await pump(tester, NomadRangeCalendar(today: today, onChanged: (a, b) => (s, e) = (a, b)));
    expect(find.text('October 2026'), findsOneWidget);
    await tester.tap(find.text('12'));
    await tester.tap(find.text('15'));
    expect((s, e), (DateTime(2026, 10, 12), DateTime(2026, 10, 15)));
    await tester.tap(find.text('20'));
    expect((s, e), (DateTime(2026, 10, 20), null), reason: 'a full range + tap starts again');
    await tester.tap(find.text('14'));
    expect((s, e), (DateTime(2026, 10, 14), null), reason: 'earlier than start restarts');
  });

  testWidgets('months slide, disabled days can not be picked', (tester) async {
    DateTime? s;
    await pump(tester, NomadRangeCalendar(today: today, firstDate: today, onChanged: (a, _) => s = a));
    await tester.tap(find.text('5').first); // Oct 5 is before firstDate
    expect(s, isNull);
    await tester.tap(find.bySemanticsLabel('Next month'));
    await tester.pumpAndSettle();
    expect(find.text('November 2026'), findsOneWidget);
  });

  testWidgets('sheet returns the chosen range', (tester) async {
    DateTimeRange? result;
    await pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await showNomadDateRangeSheet(context: context, today: today),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('11'));
    await tester.tap(find.text('13'));
    await tester.pump();
    expect(find.text('Sun 11 Oct – Tue 13 Oct'), findsOneWidget);
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(result, DateTimeRange(start: DateTime(2026, 10, 11), end: DateTime(2026, 10, 13)));
  });
}
