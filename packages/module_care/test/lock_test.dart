import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_care/module_care.dart';
import 'package:module_care/src/iroh/care_tools.dart';
import 'package:module_care/src/iroh/iroh_agent.dart';
import 'package:module_care/src/iroh/iroh_brain.dart';
import 'package:module_care/src/iroh/iroh_offline.dart';
import 'package:module_care/src/medical_lock.dart';
import 'package:module_care/src/ui/care_home.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

const _amina = NomadSession(userId: 'u', displayName: 'Amina');
final _t0 = DateTime(2026, 11, 1, 14, 20);

class _Finger implements Unlocker {
  _Finger({this.yes = true});

  bool yes;
  int asked = 0;

  @override
  Future<bool> available() async => true;

  @override
  Future<({bool ok, String? problem})> unlock(String reason) async {
    asked++;
    return (ok: yes, problem: null);
  }
}

void main() {
  testWidgets('Care shows medical details only after the fingerprint; turning the lock off asks too', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 844 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = CareStore.inMemory();
    await store.saveBasics('u', bloodType: 'O+');
    final finger = _Finger();
    final lock = MedicalLock(settings: IrohSettings(MemoryKeyValueStore()), unlocker: finger);
    addTearDown(lock.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: CareHome(store: store, session: ValueNotifier(_amina), lock: lock),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Unlock'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Your medical details are locked'), findsOneWidget);
    expect(find.text('O+'), findsNothing);

    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(finger.asked, 1);
    expect(lock.locked, isFalse);
    await tester.scrollUntilVisible(find.text('O+').first, 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('O+'), findsWidgets);

    finger.yes = false;
    expect(await lock.setEnabled(false), isFalse, reason: 'turning it off needs the owner');
    expect(lock.enabled, isTrue);
  });

  testWidgets('Iroh asks once per conversation, and nothing medical runs without it', (tester) async {
    final store = CareStore.inMemory();
    await store.saveMedication(Medication(id: 'v', userId: 'u', name: 'Ventolin', createdAt: _t0));
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            ctx = context;
            return const SizedBox();
          },
        ),
      ),
    );
    final finger = _Finger(yes: false);
    IrohAgent agent() => IrohAgent(
      tools: careAssistantTools(store),
      offline: OfflineBrain(medicines: () => ['Ventolin'], plans: () => [], now: () => _t0),
      online: () => null,
      session: _amina,
      contextOf: () => ctx,
      now: () => _t0,
      unlockMedical: () async => (await finger.unlock('Iroh would like to read your medical details')).ok,
    );

    final refused = agent();
    addTearDown(refused.dispose);
    await tester.runAsync(() => refused.say('what is my blood type'));
    expect(finger.asked, 1);
    final card = refused.items.whereType<UnlockCard>().single;
    expect(card.retry, 'what is my blood type');
    expect(
      refused.items.whereType<SaidByIroh>().last.text,
      'Your medical details are locked. Tap Unlock below and I will answer.',
    );

    // The Unlock button, right there in the conversation: then the answer.
    finger.yes = true;
    await tester.runAsync(() => refused.unlockAndRetry(card));
    expect(finger.asked, 2);
    expect(card.done, isTrue);
    expect(refused.items.whereType<SaidByIroh>().last.text, contains('Blood type'));
    expect(refused.items.whereType<SaidByPerson>(), hasLength(1), reason: 'the question is not repeated on screen');
    finger.yes = false;

    finger.yes = true;
    final talk = agent();
    addTearDown(talk.dispose);
    await tester.runAsync(() => talk.say('what is my blood type'));
    await tester.runAsync(() => talk.say('what medicines do I take'));
    expect(finger.asked, 3, reason: 'once in this conversation, not for every question');
    expect(talk.medicalUnlocked, isTrue);

    final next = agent();
    addTearDown(next.dispose);
    await tester.runAsync(() => next.say('what is my blood type'));
    expect(finger.asked, 4, reason: 'a new conversation asks again');
  });

  test('breathing and places nearby are not medical details', () {
    expect(IrohAgent.touchesMedical('care_breathing'), isFalse);
    expect(IrohAgent.touchesMedical('care_find_nearby'), isFalse);
    expect(IrohAgent.touchesMedical('care_get_medical_card'), isTrue);
    expect(const ToolCall(id: 'x', name: 'care_log_dose', args: {}).name, 'care_log_dose');
  });
}
