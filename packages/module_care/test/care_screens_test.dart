import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_care/module_care.dart';
import 'package:module_care/src/ui/care_home.dart';
import 'package:module_care/src/ui/care_home_parts.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

const _amina = NomadSession(userId: 'amina', displayName: 'Amina', email: 'a@x.co');

Future<CareStore> pumpCare(WidgetTester tester, {CareStore? store, ThemeData? theme}) async {
  tester.view
    ..physicalSize = const Size(390 * 3, 844 * 3)
    ..devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final s = store ?? CareStore.inMemory();
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? NomadTheme.dark(),
      home: CareHome(store: s, session: ValueNotifier(_amina)),
    ),
  );
  await tester.pumpAndSettle();
  return s;
}

Future<void> enter(WidgetTester tester, String label, String value) async {
  final field = find.descendant(
    of: find.ancestor(of: find.text(label), matching: find.byType(NomadTextField)),
    matching: find.byType(TextField),
  );
  await tester.enterText(field.last, value);
}

/// Scrolls the top-most list until [text] is built, then taps it.
Future<void> tapText(WidgetTester tester, String text) async {
  if (find.text(text).evaluate().isEmpty) {
    // The page's vertical list, not a text field's own (horizontal) scroller.
    // (Nor the list of steps inside a plan, which does not scroll by itself.)
    final pages = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down && w.physics is! NeverScrollableScrollPhysics,
    );
    await tester.scrollUntilVisible(find.text(text), 200, scrollable: pages.last, maxScrolls: 40);
  }
  await tester.ensureVisible(find.text(text).last);
  await tester.pumpAndSettle();
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('empty Care: nothing ready; each step says what to add', (tester) async {
    await pumpCare(tester);
    expect(find.text('Get ready for an emergency'), findsOneWidget);
    expect(find.text('0 of 3'), findsOneWidget);
    expect(find.text('Who should the SOS screen call?'), findsOneWidget);
  });

  testWidgets('add a contact: validation, then it becomes the primary contact', (tester) async {
    final store = await pumpCare(tester);
    await tapText(tester, 'Add a contact');
    await tapText(tester, 'Save contact');
    expect(find.text('Enter their name.'), findsOneWidget);
    expect(find.text('Enter their phone number.'), findsOneWidget);

    await enter(tester, 'Name', 'Sami');
    await enter(tester, 'Relation', 'Brother');
    await enter(tester, 'Phone', 'call him');
    await tapText(tester, 'Save contact');
    expect(find.text('Enter a number like +216 55 000 418.'), findsOneWidget);
    await enter(tester, 'Phone', '+216 55 000 418');
    await tapText(tester, 'Save contact');

    expect(store.recordFor('amina').primaryContact!.name, 'Sami');
    expect(find.text('Sami · +216 55 000 418'), findsOneWidget, reason: 'the summary card on the home');
    expect(store.recordFor('amina').readiness, 1);
    await tester.fling(find.byType(CustomScrollView), const Offset(0, 3000), 3000);
    await tester.pumpAndSettle();
    expect(find.text('1 of 3'), findsOneWidget);
  });

  testWidgets('medical card: blood type and a severe allergy, saved as you go', (tester) async {
    final store = await pumpCare(tester);
    await tapText(tester, 'Medical card');
    expect(find.text('Medical card'), findsWidgets);
    await tapText(tester, 'Blood type');
    await tapText(tester, 'O+');
    await enter(tester, 'Add an allergy', 'penicillin');
    await tapText(tester, 'Severe');
    await tapText(tester, 'Add allergy');
    final r = store.recordFor('amina');
    expect(r.basics.bloodType, 'O+');
    expect(r.allergies.single.line, 'Penicillin (severe)');
    expect(find.widgetWithText(NomadPill, 'SEVERE'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Remove Penicillin'));
    await tester.pumpAndSettle();
    expect(store.recordFor('amina').allergies, isEmpty);
    // Removed by mistake? Undo puts it back, severity and all.
    await tapText(tester, 'Undo');
    expect(store.recordFor('amina').allergies.single.line, 'Penicillin (severe)');
  });

  testWidgets('care plan: steps, review, then it counts as ready', (tester) async {
    final store = await pumpCare(tester);
    await tapText(tester, 'Write a plan');
    await tapText(tester, 'Save plan');
    expect(find.textContaining('Name the plan'), findsOneWidget);
    expect(find.text('Add at least one step.'), findsOneWidget);

    await enter(tester, 'Plan for', 'Asthma attack');
    for (final step in ['Two puffs of the blue inhaler', 'Sit upright']) {
      await enter(tester, 'Add a step', step);
      await tapText(tester, 'Add step');
    }
    // Wrong order: move "Sit upright" up.
    final handle = find.byIcon(Icons.drag_indicator).last;
    await tester.ensureVisible(handle);
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 4; i++) {
      await drag.moveBy(const Offset(0, -25));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await drag.up();
    await tester.pumpAndSettle();
    await tapText(tester, "I've checked it. Mark as reviewed");

    final plan = store.recordFor('amina').emergencyPlan!;
    expect(plan.steps, ['Sit upright', 'Two puffs of the blue inhaler']);
    expect(find.textContaining('The SOS screen offers it now.'), findsOneWidget);

    // Changing a reviewed plan takes it off the SOS screen until reviewed again.
    await enter(tester, 'Add a step', 'Call 112 if no better in 10 minutes');
    await tapText(tester, 'Add step');
    await tapText(tester, 'Save plan');
    expect(store.recordFor('amina').emergencyPlan, isNull);
    // Saved, said so, and back on Care.
    expect(find.text('Plan saved. Review it to put it on the SOS screen'), findsOneWidget);
    expect(find.text('Save plan'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.textContaining('Plan saved'), findsNothing, reason: 'the word leaves by itself');
  });

  testWidgets('the lock-screen row follows the setting: taken off, it says so at once', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 844 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = CareStore.inMemory();
    await store.saveBasics('amina', bloodType: 'O+');
    final settings = IrohSettings(MemoryKeyValueStore())..setLockScreen('amina', 'set');
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: CareHome(
          store: store,
          session: ValueNotifier(_amina),
          onLockScreen: (_) {},
          changes: settings,
          lockScreenState: (id) => settings.lockScreenFor(id) == null ? null : true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The medical card's own page (its summary card on the home opens it).
    await tapText(tester, 'Medical card');
    expect(find.text('Set'), findsOneWidget);
    settings.setLockScreen('amina', null);
    await tester.pumpAndSettle();
    expect(find.text('Set'), findsNothing);
    expect(find.text('For a paramedic, without unlocking'), findsOneWidget);
  });

  test('doses due today: the first time not ticked off, late ones marked, the earliest first', () {
    final now = DateTime(2026, 11, 10, 14, 30);
    Medication med(String id, List<String> times, {bool asNeeded = false}) =>
        Medication(id: id, userId: 'amina', name: id, createdAt: now, times: times, asNeeded: asNeeded);
    final due = dosesDue(
      [
        med('evening', ['20:00']),
        med('twice', ['08:00', '14:00']),
        med('done', ['08:00']),
        med('needed', [], asNeeded: true),
      ],
      now,
      (id) => switch (id) {
        'twice' || 'done' => 1,
        _ => 0,
      },
    );
    expect(
      [for (final d in due) (d.medication.name, d.time, d.late)],
      [('twice', '14:00', true), ('evening', '20:00', false)],
    );
  });

  testWidgets('the home: Today offers Taken, tiles for what is urgent, one card per kind of record', (tester) async {
    final store = CareStore.inMemory();
    final now = DateTime.now();
    await store.saveMedication(
      Medication(id: 'm', userId: 'amina', name: 'Doliprane', dose: '1000 mg', createdAt: now, times: const ['23:59']),
    );
    await pumpCare(tester, store: store);
    expect(find.text('TODAY'), findsOneWidget);
    expect(find.text('Doliprane · 1000 mg'), findsOneWidget);
    await tapText(tester, 'Taken');
    expect(store.takenOn('m', now), 1);
    expect(find.text('TODAY'), findsNothing, reason: 'nothing left today: the strip takes no room');

    for (final tile in ['Safety check-in', 'First aid', 'Doctor card', 'New appointment']) {
      await tester.scrollUntilVisible(find.text(tile), 200, scrollable: find.byType(Scrollable).first);
    }
    await tester.scrollUntilVisible(find.text('1 medicine'), 200, scrollable: find.byType(Scrollable).first);
    // The list itself is one tap away.
    await tapText(tester, 'Medicines');
    expect(find.text('Read a prescription'), findsNothing);
    expect(find.text('Add a medicine'), findsWidgets);
    expect(find.textContaining('1000 mg'), findsWidgets);
  });
}
