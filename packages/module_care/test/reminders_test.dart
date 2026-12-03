import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_care/module_care.dart';
import 'package:module_care/src/data/medicine_times.dart';
import 'package:module_care/src/reminders.dart';
import 'package:module_care/src/ui/care_sheets.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

class _Reminders implements Reminders {
  bool permission = true;
  int asked = 0;
  List<Medication>? planned;
  List<({String id, DateTime at})> tapped = [];

  @override
  Future<bool> allowed() async => permission && asked > 0;

  @override
  Future<bool> ask() async {
    asked++;
    return permission;
  }

  @override
  Future<void> plan(List<Medication> medicines) async => planned = medicines;

  @override
  Future<List<({String id, DateTime at})>> taken() async {
    final t = tapped;
    tapped = [];
    return t;
  }

  @override
  Future<String?> zone() async => 'Africa/Tunis';
}

void main() {
  final start = DateTime(2026, 11, 1);

  test('times and days read from how a schedule is said', () {
    final course = guessSchedule('3 times a day, for 5 days', start: start);
    expect(course.times, ['08:00', '14:00', '20:00']);
    expect(course.endDate, DateTime(2026, 11, 5));
    expect(guessSchedule('Twice a day', start: start).times, ['08:00', '20:00']);
    expect(guessSchedule('Morning and evening, for 2 weeks', start: start).endDate, DateTime(2026, 11, 14));
    expect(guessSchedule('Every 8 hours', start: start).times, ['00:00', '08:00', '16:00']);
    expect(guessSchedule('At night', start: start).times, ['21:00']);
    expect(guessSchedule('Once a day at bedtime', start: start).times, ['21:00']);
    final needed = guessSchedule('When needed', start: start);
    expect(needed.asNeeded, isTrue);
    expect(needed.times, isEmpty);
    expect(
      guessSchedule('With food', start: start).isEmpty,
      isTrue,
      reason: 'nothing guessed from what it does not say',
    );
  });

  test('a medicine says when, and is taken only within its days', () {
    final m = Medication(
      id: 'a',
      userId: 'u',
      name: 'Augmentin',
      times: const ['08:00', '20:00'],
      startDate: DateTime(2026, 11, 1),
      endDate: DateTime(2026, 11, 7),
      createdAt: start,
    );
    expect(m.whenLine, '08:00 · 20:00 · until 7 Nov');
    expect(m.activeOn(DateTime(2026, 11, 7, 23)), isTrue);
    expect(m.activeOn(DateTime(2026, 11, 8)), isFalse);
    expect(m.activeOn(DateTime(2026, 10, 31)), isFalse);
  });

  test('times and days are kept with the medicine', () async {
    final store = CareStore.inMemory();
    await store.saveMedication(
      Medication(
        id: 'a',
        userId: 'u',
        name: 'Augmentin',
        times: const ['08:00', '20:00'],
        startDate: start,
        endDate: DateTime(2026, 11, 7),
        remind: true,
        homeZone: 'Africa/Tunis',
        createdAt: start,
      ),
    );
    final m = store.medicationById('a')!;
    expect(m.times, ['08:00', '20:00']);
    expect(m.endDate, DateTime(2026, 11, 7));
    expect(m.remind, isTrue);
    expect(m.homeZone, 'Africa/Tunis');
  });

  testWidgets("the phone rings for the signed-in person's reminded medicines, and Taken is logged", (tester) async {
    final store = CareStore.inMemory();
    final session = ValueNotifier<NomadSession?>(
      const NomadSession(userId: 'u', displayName: 'Amina', email: 'a@example.com'),
    );
    final settings = IrohSettings(MemoryKeyValueStore());
    final phone = _Reminders();
    final keeper = ReminderKeeper(store: store, session: session, settings: settings, reminders: phone);
    addTearDown(keeper.dispose);
    final ringing = Medication(
      id: 'a',
      userId: 'u',
      name: 'Augmentin',
      times: const ['08:00'],
      remind: true,
      createdAt: start,
    );
    await store.saveMedication(ringing);
    await store.saveMedication(
      Medication(id: 'b', userId: 'u', name: 'Ventolin', asNeeded: true, remind: true, createdAt: start),
    );
    await tester.pump();
    expect(phone.planned!.map((m) => m.id), ['a'], reason: 'when needed never rings');
    expect(settings.homeZone, 'Africa/Tunis', reason: 'home: where reminders were first set');

    phone.tapped = [(id: 'a', at: DateTime(2026, 11, 1, 8, 2))];
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump();
    expect(store.lastTaken('a'), DateTime(2026, 11, 1, 8, 2));

    session.value = null;
    await tester.pump();
    expect(phone.planned, isEmpty, reason: 'signed out: nothing rings');
  });

  testWidgets('the medicine sheet: "Twice a day" fills in the times; Remind me asks first', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 1400 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = CareStore.inMemory();
    final phone = _Reminders();
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: NomadButton(
                label: 'open',
                onPressed: () => showMedicationSheet(context, store: store, userId: 'u', reminders: phone),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Augmentin');
    await tester.tap(find.text('Twice a day'));
    await tester.pumpAndSettle();
    expect(find.text('08:00'), findsOneWidget);
    expect(find.text('20:00'), findsOneWidget);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(phone.asked, 1);
    await tester.tap(find.text('Save medicine'));
    await tester.pumpAndSettle();
    final m = store.recordFor('u').medications.single;
    expect(m.times, ['08:00', '20:00']);
    expect(m.remind, isTrue);
    expect(m.startDate, DateUtils.dateOnly(DateTime.now()));
  });
}
