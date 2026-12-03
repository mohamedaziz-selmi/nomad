import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_events/src/event_form.dart';
import 'package:module_events/src/models.dart';
import 'package:nomad_ui/nomad_ui.dart';

void main() {
  Future<NomadEvent?> open(WidgetTester tester, {NomadEvent? initial}) async {
    NomadEvent? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => result = await Navigator.of(context).push<NomadEvent>(
                MaterialPageRoute(
                  builder: (_) => EventFormPage(userId: 'qa', initial: initial),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('a title is required and labels are readable', (tester) async {
    await open(tester);
    expect(find.text('Activity'), findsOneWidget);
    expect(find.text('Meal'), findsOneWidget);
    expect(find.text('Medical appointment'), findsNothing);
    expect(find.text('touristActivity'), findsNothing);
    await tester.scrollUntilVisible(
      find.widgetWithText(NomadButton, 'Add event'),
      300,
      scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NomadButton, 'Add event'));
    await tester.pump();
    expect(find.text('Give the event a title.'), findsOneWidget);
  });

  testWidgets('a valid event is returned with its choices', (tester) async {
    NomadEvent? saved;
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async =>
                  saved = await Navigator.of(context)
                      .push<NomadEvent>(MaterialPageRoute(builder: (_) => const EventFormPage(userId: 'qa'))),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'QA museum visit');
    await tester.tap(find.text('Meal'));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.widgetWithText(NomadButton, 'Add event'),
      300,
      scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NomadButton, 'Add event'));
    await tester.pumpAndSettle();
    expect(saved?.title, 'QA museum visit');
    expect(saved?.type, NomadEventType.meal);
    expect(saved?.currency, 'USD');
    expect(saved!.endsAt.isAfter(saved!.startsAt), isTrue);
  });
}
