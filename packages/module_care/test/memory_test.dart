import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_care/module_care.dart';
import 'package:module_care/src/data/conversations.dart';
import 'package:module_care/src/iroh/care_tools.dart';
import 'package:module_care/src/iroh/iroh_agent.dart';
import 'package:module_care/src/iroh/iroh_offline.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _amina = NomadSession(userId: 'amina', displayName: 'Amina');
final _t0 = DateTime(2026, 11, 1, 14, 20);

void main() {
  test('conversations are kept per person, from their first words, and survive a restart', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('nomad-memory-');
    final db = await databaseFactoryFfi.openDatabase('${dir.path}${Platform.pathSeparator}nomad.db');
    addTearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });
    var store = await CareStore.open(db);
    final m = store.conversations;
    await m.addLine('c1', 'amina', fromIroh: true, text: 'Good afternoon.', at: _t0);
    expect(m.forUser('amina'), isEmpty, reason: 'only his greeting: nothing to keep');
    await m.addLine('c1', 'amina', fromIroh: false, text: 'I twisted my ankle in Sintra', at: _t0);
    await m.addLine('c1', 'amina', fromIroh: true, text: 'Rest it and keep it raised.', at: _t0);
    await m.finish('c1', digest: 'They said: "I twisted my ankle in Sintra"');
    await m.markMedical('c1');
    await m.addLine('c2', 'sami', fromIroh: false, text: 'Hello', at: _t0);

    store = await CareStore.open(db);
    final c = store.conversations.forUser('amina').single;
    expect((c.title, c.lines.length, c.medical), ('I twisted my ankle in Sintra', 2, true));
    expect(c.digest, contains('ankle'));
    expect(store.conversations.forUser('sami'), hasLength(1));

    final hits = store.conversations.search('amina', 'what did I say about my ankle?');
    expect(hits.single.line.text, 'I twisted my ankle in Sintra');
    expect(store.conversations.search('amina', 'ankle', medical: false), isEmpty, reason: 'locked until unlocked');

    await store.eraseUser('amina');
    expect(store.conversations.forUser('amina'), isEmpty);
  });

  test('his last line ">> a | b" becomes buttons and is not said', () {
    final (said, ideas) = IrohAgent.splitSuggestions(
      'Rest it tonight.\n>> Pharmacies open near me | Note what happened',
    );
    expect(said, 'Rest it tonight.');
    expect(ideas, ['Pharmacies open near me', 'Note what happened']);
    expect(IrohAgent.splitSuggestions('Just words.'), ('Just words.', const <String>[]));
  });

  testWidgets('the agent keeps the conversation, marks it medical, and leaves a digest', (tester) async {
    final store = CareStore.inMemory();
    await store.saveMedication(Medication(id: 'v', userId: 'amina', name: 'Ventolin', createdAt: _t0));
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
    final agent = IrohAgent(
      tools: careAssistantTools(store),
      offline: OfflineBrain(medicines: () => ['Ventolin'], plans: () => [], now: () => _t0),
      online: () => null,
      session: _amina,
      contextOf: () => ctx,
      now: () => _t0,
      memory: store.conversations,
      conversationId: 'c',
      suggestOffline: (tool) => tool == 'care_log_dose' ? ['What else do I take?'] : const [],
    );
    addTearDown(agent.dispose);
    final saying = agent.say('I just took my ventolin');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    for (final q in agent.items.whereType<Question>()) {
      agent.answer(q, true);
    }
    await tester.runAsync(() => saying);
    await tester.runAsync(agent.finish);
    final kept = store.conversations.byId('c')!;
    expect(kept.lines.first.text, 'I just took my ventolin');
    expect(kept.medical, isTrue, reason: 'a dose is a medical detail');
    expect(kept.digest, contains('I just took my ventolin'));
    expect(agent.suggestions, ['What else do I take?']);
  });

  test('no memory when "Remember" is off: nothing kept', () async {
    final m = ConversationStore(null);
    expect(m.forUser('amina'), isEmpty);
  });
}
