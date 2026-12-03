import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_care/module_care.dart';
import 'package:module_care/src/ui/appointments.dart';
import 'package:module_care/src/ui/first_aid.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

final _now = DateTime(2026, 11, 10, 14);

Appointment _a(String id, DateTime at, {bool remind = true, String userId = 'u'}) => Appointment(
  id: id,
  userId: userId,
  title: 'Dentist',
  at: at,
  doctor: 'Dr Ben Salah',
  place: 'Clinique El Manar',
  remind: remind,
  createdAt: _now,
);

class _Planned implements DatedReminders {
  final plans = <String, List<DatedReminder>>{};
  @override
  Future<bool> allowed() async => true;
  @override
  Future<bool> ask() async => true;
  @override
  Future<void> plan(String group, List<DatedReminder> reminders) async => plans[group] = reminders;
  @override
  Future<int> pending(String group) async => plans[group]?.length ?? 0;
}

void main() {
  test('when: today, tomorrow, a date; the year only when it is another one', () {
    expect(appointmentWhen(DateTime(2026, 11, 10, 16, 5), _now), 'Today 16:05');
    expect(appointmentWhen(DateTime(2026, 11, 11, 9), _now), 'Tomorrow 09:00');
    expect(appointmentWhen(DateTime(2026, 11, 19, 9), _now), 'Thu 19 Nov 09:00');
    expect(appointmentWhen(DateTime(2027, 1, 4, 9), _now), 'Mon 4 Jan 2027 09:00');
  });

  test('reminders: the day before and an hour before, only what is still to come', () {
    final r = appointmentReminders([
      _a('far', DateTime(2026, 11, 13, 9)),
      _a('soon', DateTime(2026, 11, 10, 18)), // its day-before has passed
      _a('now', DateTime(2026, 11, 10, 14, 30)), // both have passed
      _a('quiet', DateTime(2026, 11, 13, 9), remind: false),
      _a('gone', DateTime(2026, 11, 9, 9)),
    ], _now);
    expect(r.map((x) => x.id), ['far@day', 'far@hour', 'soon@hour']);
    expect(r.first.at, DateTime(2026, 11, 12, 9));
    expect(r.first.title, 'Dentist tomorrow at 09:00');
    expect(r.first.body, 'Medical appointment · 09:00 · Dr Ben Salah · Clinique El Manar');
    expect(r.last.at, DateTime(2026, 11, 10, 17));
  });

  test('the store keeps each person their own, soonest first; deleting removes it', () async {
    final store = CareStore.inMemory();
    await store.saveAppointment(_a('b', DateTime(2026, 11, 20, 9)));
    await store.saveAppointment(_a('a', DateTime(2026, 11, 12, 9)));
    await store.saveAppointment(_a('x', DateTime(2026, 11, 11, 9), userId: 'other'));
    expect(store.appointmentsFor('u').map((a) => a.id), ['a', 'b']);
    await store.deleteAppointment('a');
    expect(store.appointmentsFor('u').map((a) => a.id), ['b']);
    expect(store.appointmentById('a'), isNull);
  });

  test('the phone is planned again after a change, and cleared when someone signs out', () async {
    final store = CareStore.inMemory();
    final session = ValueNotifier<NomadSession?>(const NomadSession(userId: 'u', displayName: 'Amina'));
    final phone = _Planned();
    AppointmentKeeper(store: store, session: session, reminders: phone, clock: () => _now);
    await store.saveAppointment(_a('a', DateTime(2026, 11, 13, 9)));
    await Future<void>.delayed(Duration.zero);
    expect(phone.plans['care.appointments.u']!.map((r) => r.id), ['a@day', 'a@hour']);
    session.value = null;
    await Future<void>.delayed(Duration.zero);
    expect(phone.plans['care.appointments.u'], isEmpty);
  });

  testWidgets('the sheet: a title is required; saving stores the appointment', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 1400 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = CareStore.inMemory();
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  body: AppointmentSheet(store: store, userId: 'u', clock: () => _now),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Tomorrow'), findsOneWidget);
    expect(find.text('09:00'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(find.text('Say what the appointment is for.'), findsOneWidget);
    expect(store.appointmentsFor('u'), isEmpty);
    await tester.enterText(find.byType(TextField).first, 'Blood test');
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final saved = store.appointmentsFor('u').single;
    expect((saved.title, saved.at, saved.remind), ('Blood test', DateTime(2026, 11, 11, 9), true));
  });

  testWidgets('first aid: leaving the page stops him talking', (tester) async {
    final said = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: FirstAidGuidePage(guide: FirstAidGuide.byId('cpr')!, speak: said.add),
      ),
    );
    await tester.pump();
    expect(said.single, isNotEmpty);
    await tester.pumpWidget(const SizedBox());
    expect(said.last, '', reason: 'an empty line is silence');
  });
}
