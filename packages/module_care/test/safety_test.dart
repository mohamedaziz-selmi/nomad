import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_care/module_care.dart';
import 'package:module_care/src/check_in.dart';
import 'package:module_care/src/iroh/iroh_agent.dart';
import 'package:module_care/src/iroh/iroh_offline.dart';
import 'package:module_care/src/ui/first_aid.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

const _amina = NomadSession(userId: 'u', displayName: 'Amina');
final _t0 = DateTime(2026, 11, 10, 14);

class _Phone implements CheckInService {
  bool permission = true;
  CheckIn? now;
  String? number, message;

  @override
  Future<bool> allowed() async => permission;

  @override
  Future<CheckIn?> current() async => now;

  @override
  Future<void> start({
    required DateTime deadline,
    required int graceMinutes,
    required String number,
    required String contact,
    required String message,
  }) async {
    this.number = number;
    this.message = message;
    now = CheckIn(deadline: deadline, graceMinutes: graceMinutes, contact: contact);
  }

  @override
  Future<void> safe() async => now = null;

  @override
  Future<void> extend(int minutes) async => now = CheckIn(
    deadline: now!.deadline.add(Duration(minutes: minutes)),
    graceMinutes: now!.graceMinutes,
    contact: now!.contact,
  );
}

Future<CareStore> _store({bool contact = true}) async {
  final s = CareStore.inMemory();
  if (contact) {
    await s.saveContact(CareContact(id: 'c', userId: 'u', name: 'Sami', phone: '+216 55 000 418', createdAt: _t0));
  }
  return s;
}

void main() {
  test('the text says who, until when, what for and where they were', () {
    final text = checkInMessage(
      name: 'Amina',
      deadline: DateTime(2026, 11, 10, 16),
      setAt: _t0,
      note: 'Hiking to Cabo da Roca',
      place: (latitude: 38.7806, longitude: -9.4989),
    );
    expect(text, contains('Amina set a safety check-in and has not confirmed being safe by 16:00'));
    expect(text, contains('"Hiking to Cabo da Roca"'));
    expect(text, contains('at 14:00, when they set it: https://maps.google.com/?q=38.78060,-9.49890'));
    expect(checkInMessage(name: null, deadline: _t0, setAt: _t0), contains('Their location is not known.'));
  });

  test('a check-in needs a contact and the permission; a short one waits one minute, not five', () async {
    final phone = _Phone();
    final none = (await _store(contact: false)).recordFor('u');
    Future<String?> start(CareRecord card, Duration after) =>
        startCheckIn(service: phone, card: card, session: _amina, after: after, now: _t0);
    expect(await start(none, const Duration(hours: 1)), contains('emergency contact first'));
    final card = (await _store()).recordFor('u');
    phone.permission = false;
    expect(await start(card, const Duration(hours: 1)), contains('permission'));
    expect(phone.now, isNull);
    phone.permission = true;
    expect(await start(card, const Duration(minutes: 15)), isNull);
    expect(
      (phone.number, phone.now!.graceMinutes, phone.now!.deadline),
      ('+216 55 000 418', 1, DateTime(2026, 11, 10, 14, 15)),
    );
    await start(card, const Duration(hours: 2));
    expect(phone.now!.graceMinutes, 5);
  });

  testWidgets('the sheet: start, see the time, then "I\'m safe" ends it', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 844 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final phone = _Phone();
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: Scaffold(
          body: CheckInSheet(store: await _store(), session: _amina, service: phone, clock: () => _t0),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('1 hour'));
    await tester.pump();
    await tester.tap(find.text('Start'));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.text('Back by 15:00'), findsOneWidget);
    expect(find.textContaining('Sami is texted at 15:05'), findsOneWidget);
    await tester.tap(find.text("I'm safe"));
    await tester.pump();
    await tester.pump();
    expect(phone.now, isNull);
    expect(find.text('Start'), findsOneWidget);
    // The sheet's refresh timer ends with it.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('first aid: steps one at a time, read aloud; CPR counts on the beat', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 1200 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final said = <String>[];
    final cpr = FirstAidGuide.byId('cpr')!;
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: FirstAidGuidePage(guide: cpr, speak: said.add),
      ),
    );
    await tester.pump();
    expect(said.single, cpr.steps.first);
    expect(find.text('Step 1 of ${cpr.steps.length}'), findsOneWidget);
    await tester.tap(find.text('Next step'));
    await tester.pump();
    expect(said.last, cpr.steps[1]);
    // The first step has slid away.
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('Start the beat'));
    await tester.pump();
    expect(find.text('1'), findsOneWidget);
    // 110 a minute: one push every 545 ms.
    await tester.pump(const Duration(milliseconds: 546 * 3));
    expect(find.text('4'), findsOneWidget);
    await tester.tap(find.text('Stop the beat'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('110'), findsOneWidget);
  });

  test('every guide starts by getting help, and none is behind the fingerprint', () {
    for (final g in FirstAidGuide.all) {
      final early = g.steps.take(g.id == 'choking' || g.id == 'burn' ? g.steps.length : 2).join(' ');
      expect(early, contains('emergency number'), reason: g.title);
    }
    expect(IrohAgent.touchesMedical('care_first_aid'), isFalse);
    expect(IrohAgent.touchesMedical('care_check_in'), isFalse);
  });

  test('offline: "check on me in 2 hours", "I\'m safe", "how do I do CPR"', () {
    final brain = OfflineBrain(medicines: () => [], plans: () => [], now: () => _t0);
    const tools = {'care_check_in', 'care_check_in_safe', 'care_first_aid'};
    expect(brain.understand('check on me in 2 hours', tools).calls.single.args, {'minutes': 120});
    expect(brain.understand("I'm safe", tools).calls.single.name, 'care_check_in_safe');
    expect(brain.understand('how do I do CPR', tools).calls.single.args, {'topic': 'cpr'});
    expect(brain.understand('first aid', tools).calls.single.args, isEmpty);
  });

  test('the mode switch: offline-only wins over a key and consent, and is remembered', () {
    final kv = MemoryKeyValueStore();
    final settings = IrohSettings(kv, keys: {IrohProvider.groq: 'k', IrohProvider.gemini: ''})..setConsent('u', true);
    expect(settings.onlineFor('u'), isNotNull);
    settings.offlineOnly = true;
    expect(settings.onlineFor('u'), isNull);
    expect(IrohSettings(kv, keys: {IrohProvider.groq: 'k', IrohProvider.gemini: ''}).offlineOnly, isTrue);
    settings.offlineOnly = false;
    expect(settings.onlineFor('u'), isNotNull);
    settings.clearConsent('u');
    expect(settings.consent('u'), isNull, reason: 'asked again before anything is sent');
  });
}
