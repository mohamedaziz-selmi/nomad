import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_care/module_care.dart';
import 'package:module_care/src/care_carry.dart';
import 'package:module_care/src/iroh/iroh_moments.dart';
import 'package:module_care/src/iroh/iroh_screen.dart';
import 'package:module_care/src/ui/lock_screen_card.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

const _amina = NomadSession(userId: 'u', displayName: 'Amina', email: 'a@example.com');

/// The few things the check-up asks of the shell; the rest is never called.
class _Host implements ShellHost {
  _Host(this.journey, {this.network, this.sim, this.countryName, this.emergencyNumber});

  @override
  final JourneySnapshot journey;
  final String? network, sim, countryName, emergencyNumber;
  final carried = <CarryRef>{};

  @override
  ({String? network, String? sim, String? countryName, String? emergencyNumber}) get whereabouts =>
      (network: network, sim: sim, countryName: countryName, emergencyNumber: emergencyNumber);

  @override
  void uncarry(CarryRef ref) => carried.remove(ref);

  @override
  String get place => 'journey';

  @override
  bool isCarried(CarryRef ref) => carried.contains(ref);

  @override
  void carry(CarryRef ref, {BuildContext? from}) => carried.add(ref);

  @override
  VoidCallback onEmergency(VoidCallback listener) => () {};

  @override
  List<AssistantTool> get assistantTools => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('two days before a journey: what to sort out, each fixed in one tap', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 844 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = CareStore.inMemory();
    final med = Medication(id: 'm', userId: 'u', name: 'Ventolin', createdAt: DateTime(2026));
    await store.saveMedication(med);
    await store.saveContact(
      CareContact(id: 'c', userId: 'u', name: 'Sami', phone: '55 000 418', primary: true, createdAt: DateTime(2026)),
    );
    final host = _Host(JourneySnapshot(state: JourneyState.preparing, start: DateTime(2026, 11, 2)));
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        builder: (context, child) => MediaQuery(
          data: const MediaQueryData(size: Size(390, 844), disableAnimations: true),
          child: child!,
        ),
        home: IrohScreen(
          store: store,
          settings: IrohSettings(MemoryKeyValueStore()),
          session: _amina,
          host: host,
          room: true,
          clock: () => DateTime(2026, 10, 31, 20),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Before you leave on Monday'), findsOneWidget);
    expect(find.text('Pack your medicines: Ventolin'), findsOneWidget);
    expect(find.text("Sami's number has its country code, so it works abroad"), findsOneWidget);
    expect(find.text('Your card in the local language, for a doctor abroad'), findsOneWidget);

    await tester.tap(find.text('Put them in the Kit'));
    await tester.pumpAndSettle();
    expect(host.carried, {CareCarry.refFor(med)});
    expect(find.text('Put them in the Kit'), findsNothing, reason: 'packed: the line ticks itself');
  });

  test('a medicine in the Kit: its name on the token, its ingredient as the reference', () async {
    final store = CareStore.inMemory();
    await store.saveMedication(
      Medication(id: 'm', userId: 'u', name: 'Doliprane', ingredient: 'paracetamol', createdAt: DateTime(2026)),
    );
    final item = (await CareCarry(store).resolve(const CarryRef('care', 'm')))!;
    expect(item.tokenLabel, 'Doliprane');
    expect(item.referenceCode, 'paracetamol');
    expect(item.section, CarrySection.always);
    expect(await CareCarry(store).resolve(const CarryRef('care', 'gone')), isNull);

    // The doctor card and a contact can be carried too.
    await store.saveBasics('u', bloodType: 'O+');
    await store.saveContact(
      CareContact(id: 'c', userId: 'u', name: 'Sami', phone: '+216 55 000 418', createdAt: DateTime(2026)),
    );
    final card = (await CareCarry(store).resolve(CareCarry.cardRef('u')))!;
    expect((card.title, card.referenceCode, card.section), ('Doctor card', 'O+', CarrySection.always));
    final contact = (await CareCarry(store).resolve(CareCarry.contactRef(store.contactById('c')!)))!;
    expect((contact.title, contact.referenceCode), ('Sami', '+216 55 000 418'));
    expect(await CareCarry(store).resolve(const CarryRef('care', 'contact@gone')), isNull);
  });

  Future<void> open(WidgetTester tester, CareStore store, _Host host, IrohSettings settings, DateTime now) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 844 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        builder: (context, child) => MediaQuery(
          data: const MediaQueryData(size: Size(390, 844), disableAnimations: true),
          child: child!,
        ),
        home: IrohScreen(store: store, settings: settings, session: _amina, host: host, room: true, clock: () => now),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('landing in a new country: the number, the word for pharmacy, ingredients; said once', (tester) async {
    final store = CareStore.inMemory();
    await store.saveMedication(
      Medication(id: 'm', userId: 'u', name: 'Ventolin', ingredient: 'salbutamol', createdAt: DateTime(2026)),
    );
    final settings = IrohSettings(MemoryKeyValueStore());
    final host = _Host(
      JourneySnapshot(state: JourneyState.travelling, start: DateTime(2026, 11, 2)),
      network: 'PT',
      sim: 'TN',
      countryName: 'Portugal',
      emergencyNumber: '112',
    );
    await open(tester, store, host, settings, DateTime(2026, 11, 2, 14));
    expect(find.text('Welcome to Portugal'), findsOneWidget);
    expect(find.text('Emergency number here: 112'), findsOneWidget);
    expect(find.text('A pharmacy here: "Farmácia"'), findsOneWidget);
    expect(find.textContaining('salbutamol (Ventolin)'), findsOneWidget);
    expect(find.text('Your medical card on your lock screen, for a paramedic'), findsOneWidget);
    expect(settings.seen('u:${momentFor(host)!.id}'), isTrue, reason: 'his button stops showing the dot');
  });

  testWidgets('home again: unpack the Kit, and a finished course is offered for removal', (tester) async {
    final store = CareStore.inMemory();
    final course = Medication(
      id: 'a',
      userId: 'u',
      name: 'Augmentin',
      schedule: 'Morning and evening, for 7 days',
      createdAt: DateTime(2026, 10, 20),
    );
    await store.saveMedication(course);
    final host = _Host(
      JourneySnapshot(state: JourneyState.completed, start: DateTime(2026, 10, 25), end: DateTime(2026, 11, 1)),
    )..carried.add(CareCarry.refFor(course));
    await open(tester, store, host, IrohSettings(MemoryKeyValueStore()), DateTime(2026, 11, 1, 18));
    expect(find.text('Welcome home'), findsOneWidget);
    await tester.tap(find.text('Unpack them'));
    await tester.pumpAndSettle();
    expect(host.carried, isEmpty);
    expect(find.textContaining('Augmentin: the course'), findsOneWidget);
    await tester.tap(find.text('Remove it from your card'));
    await tester.pumpAndSettle();
    expect(store.medicationById('a'), isNull);
  });

  test('a course is over after its days, not before; no duration, never', () {
    final since = DateTime(2026, 10, 20);
    expect(courseOver('Twice a day, for 7 days', since, DateTime(2026, 10, 26)), isFalse);
    expect(courseOver('Twice a day, for 7 days', since, DateTime(2026, 10, 28)), isTrue);
    expect(courseOver('Every morning, for 2 weeks', since, DateTime(2026, 10, 30)), isFalse);
    expect(courseOver('When needed', since, DateTime(2027)), isFalse);
  });

  testWidgets('the lock-screen card: drawn, set as the lock screen, and remembered', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 844 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = CareStore.inMemory();
    await store.saveItem(
      HealthItem(
        id: 'p',
        userId: 'u',
        kind: HealthItemKind.allergy,
        name: 'Penicillin',
        severity: Severity.severe,
        createdAt: DateTime(2026),
      ),
    );
    final settings = IrohSettings(MemoryKeyValueStore());
    final lock = _Lock();
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: Scaffold(
          body: LockScreenSheet(store: store, settings: settings, userId: 'u', name: 'Amina', lockScreen: lock),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Penicillin (severe)'), findsOneWidget);
    expect(find.byType(CardQrCode), findsOneWidget, reason: 'the whole card, for a phone camera');
    expect(
      cardQrText(store.recordFor('u'), name: 'Amina'),
      'MEDICAL INFORMATION\nName: Amina\nALLERGIES: Penicillin (severe)',
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('Set as my lock screen'));
      for (var i = 0; i < 20 && lock.png == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await tester.pump();
    expect(lock.png, isNotNull);
    expect(lock.png!.sublist(1, 4), 'PNG'.codeUnits);
    expect(settings.lockScreenFor('u'), lockScreenSignature(store.recordFor('u'), null));
  });
}

class _Lock implements LockScreen {
  Uint8List? png;
  bool cleared = false;

  @override
  Future<void> set(Uint8List png) async => this.png = png;

  @override
  Future<void> clear() async => cleared = true;
}
