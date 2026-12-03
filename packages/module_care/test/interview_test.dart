import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_care/module_care.dart';
import 'package:module_care/src/iroh/iroh_interview.dart';
import 'package:nomad_ui/nomad_ui.dart';

void main() {
  Future<void> open(WidgetTester tester, CareStore store) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 844 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        builder: (context, child) =>
            MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
        home: IrohInterview(store: store, userId: 'u'),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final button = find.widgetWithText(NomadButton, label).last;
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String text, String then) async {
    await tester.enterText(find.byType(TextField), text);
    await tap(tester, then);
  }

  testWidgets('Iroh fills in the card one question at a time, saving each answer', (tester) async {
    final store = CareStore.inMemory();
    await open(tester, store);
    expect(find.textContaining('fill in your card together'), findsOneWidget);

    await tap(tester, 'O+');
    expect(store.recordFor('u').basics.bloodType, 'O+');

    await tap(tester, 'Penicillin');
    await tap(tester, 'That is all');
    expect(find.text('How bad does a reaction to penicillin get?'), findsOneWidget);
    await tap(tester, 'Severe');
    expect(store.recordFor('u').allergies.single.line, 'Penicillin (severe)');
    expect(find.text('Then a responder sees it first, in red.'), findsOneWidget);

    await tap(tester, 'Asthma');
    await tap(tester, 'That is all');
    expect(store.recordFor('u').conditions.single.name, 'Asthma');

    await tap(tester, 'Yes');
    await type(tester, 'ventolin', 'Next');
    await tap(tester, 'Twice a day');
    final med = store.recordFor('u').medications.single;
    expect(med.name, 'Ventolin');
    expect(med.times, ['08:00', '20:00'], reason: 'the times, guessed from the answer');
    expect(find.textContaining('Another medicine to add?'), findsOneWidget);
    await tap(tester, 'No more');

    await type(tester, 'sami', 'Next');
    await type(tester, '5500', 'Next');
    expect(find.text('A number like +216 55 000 418.'), findsOneWidget);
    await type(tester, '+216 55 000 418', 'Next');
    await tap(tester, 'Brother');
    final contact = store.recordFor('u').primaryContact!;
    expect((contact.name, contact.relation, contact.phone), ('Sami', 'Brother', '+216 55 000 418'));

    await tap(tester, 'Nothing else');
    expect(find.textContaining('Your card is ready.'), findsOneWidget);
    expect(find.textContaining('add '), findsNothing, reason: 'nothing important is missing');
  });

  testWidgets('a card already filled in: he checks it and asks only what is missing', (tester) async {
    final store = CareStore.inMemory();
    await store.saveBasics('u', bloodType: 'A-', notes: 'Contact lenses');
    await store.saveContact(
      CareContact(
        id: 'c',
        userId: 'u',
        name: 'Sami',
        phone: '+216 55 000 418',
        primary: true,
        createdAt: DateTime(2026),
      ),
    );
    await open(tester, store);
    expect(find.text('Your card says blood type A-. Is that right?'), findsOneWidget);
    await tap(tester, 'Yes');
    await tap(tester, 'None');
    await tap(tester, 'None');
    await tap(tester, 'No');
    expect(find.text('Sami is the one the SOS screen calls. Good.'), findsOneWidget);
    expect(find.textContaining('Your card is as it was.'), findsOneWidget, reason: 'the note was there: no question');
    expect(store.recordFor('u').basics.bloodType, 'A-');
  });
}
