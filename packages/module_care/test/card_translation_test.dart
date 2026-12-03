import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:module_care/module_care.dart';
import 'package:module_care/src/data/card_translation.dart';
import 'package:module_care/src/ui/card_language_sheet.dart';
import 'package:module_care/src/ui/doctor_card.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

const _amina = NomadSession(userId: 'u', displayName: 'Amina', email: 'a@example.com');

Future<CareStore> _card() async {
  final s = CareStore.inMemory();
  await s.saveItem(
    HealthItem(
      id: 'a',
      userId: 'u',
      kind: HealthItemKind.allergy,
      name: 'Penicillin',
      severity: Severity.severe,
      createdAt: DateTime(2026),
    ),
  );
  await s.saveMedication(
    Medication(
      id: 'm',
      userId: 'u',
      name: 'Doliprane',
      dose: '1000 mg',
      schedule: '3 times a day',
      ingredient: 'paracetamol',
      createdAt: DateTime(2026),
    ),
  );
  return s;
}

/// A fake model that answers in Portuguese: no credits are spent in tests.
http.Client _portuguese(List<Map<String, Object?>> seen) => MockClient((r) async {
  final body = jsonDecode(r.body) as Map<String, Object?>;
  seen.add(body);
  final items = jsonDecode(((body['messages']! as List).last as Map)['content'] as String) as List;
  final out = {
    for (final i in items.cast<Map<String, Object?>>())
      i['id']: switch (i['kind']) {
        'allergy' => 'Penicilina (grave)',
        'medicine' => 'Doliprane (paracetamol) · 1000 mg · 3 vezes por dia',
        _ => '?',
      },
  };
  return http.Response(
    jsonEncode({
      'choices': [
        {
          'message': {
            'content': jsonEncode({'translations': out}),
          },
        },
      ],
    }),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
});

void main() {
  test('languages: by country, by name; labels are built in', () {
    expect(CardLanguage.forCountry('pt')?.native, 'Português');
    expect(CardLanguage.forCountry('MX')?.code, 'es');
    expect(CardLanguage.named('portuguese')?.code, 'pt');
    expect(CardLanguage.named('Español')?.code, 'es');
    expect(CardLanguage.byCode('de')!.blood, 'Blutgruppe');
  });

  test('one request, the ingredient given as a hint; answers mapped back to each entry', () async {
    final store = await _card();
    final seen = <Map<String, Object?>>[];
    final t = CardTranslator(provider: IrohProvider.groq, apiKey: 'k', client: _portuguese(seen));
    final values = await t.translate(sourcesOf(store.recordFor('u')), CardLanguage.byCode('pt')!);
    expect(seen, hasLength(1));
    expect(seen.single['response_format'], {'type': 'json_object'});
    final sent = jsonDecode(((seen.single['messages']! as List).last as Map)['content'] as String) as List;
    expect((sent.last as Map)['ingredient'], 'paracetamol');
    expect(values['Penicillin (severe)'], 'Penicilina (grave)');
  });

  test('the SOS card carries the language of the country the phone is in, else the latest', () async {
    final store = await _card();
    final r = store.recordFor('u');
    await store.saveTranslation(
      CardTranslation(
        userId: 'u',
        lang: 'pt',
        values: {r.allergies.single.line: 'Penicilina (grave)'},
        updatedAt: DateTime(2026, 1, 1),
      ),
    );
    await store.saveTranslation(
      CardTranslation(
        userId: 'u',
        lang: 'es',
        values: {r.allergies.single.line: 'Penicilina (grave, es)'},
        updatedAt: DateTime(2026, 2, 1),
      ),
    );
    var country = 'PT';
    final info = CareEmergencyInfo(store: store, session: ValueNotifier(_amina), country: () => country);
    var t = info.medicalCard()!.translation!;
    expect(t.language, 'Português');
    expect(t.labels['allergies'], 'Alergias');
    expect(t.allergies, ['Penicilina (grave)']);
    expect(t.medications.single, r.medications.single.line, reason: 'not translated yet: shown as written');
    country = 'JP';
    t = info.medicalCard()!.translation!;
    expect(t.language, 'Español', reason: 'nothing for Japan: the one prepared last');
  });

  testWidgets('the sheet prepares the card in a language, kept for offline', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 900 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = await _card();
    final settings = IrohSettings(MemoryKeyValueStore(), keys: {IrohProvider.groq: 'k', IrohProvider.gemini: ''})
      ..setConsent('u', true);
    final seen = <Map<String, Object?>>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: Scaffold(
          body: CardLanguageSheet(
            store: store,
            settings: settings,
            userId: 'u',
            translator: () => CardTranslator(provider: IrohProvider.groq, apiKey: 'k', client: _portuguese(seen)),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Português · Portuguese'));
    await tester.pumpAndSettle();
    final t = store.translation('u', 'pt')!;
    expect(t.of('Penicillin (severe)'), 'Penicilina (grave)');
    expect(t.missing(store.recordFor('u')), 0);
  });

  for (final still in [false, true]) {
    testWidgets(
      'the doctor card turns over: English on the front, Portuguese on the back${still ? ' (reduced motion)' : ''}',
      (tester) async {
        final store = await _card();
        final r = store.recordFor('u');
        final t = CardTranslation(
          userId: 'u',
          lang: 'pt',
          values: {r.allergies.single.line: 'Penicilina (grave)'},
          updatedAt: DateTime(2026),
        );
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: still),
              child: child!,
            ),
            home: DoctorCard(record: r, name: 'Amina', translation: t),
          ),
        );
        expect(find.text('ALLERGIES'), findsOneWidget);
        expect(find.text(r.allergies.single.line), findsOneWidget);
        expect(find.text('Penicilina (grave)'), findsNothing);
        await tester.tap(find.text('Português'));
        await tester.pumpAndSettle();
        expect(find.text('ALERGIAS'), findsOneWidget);
        expect(find.text('Penicilina (grave)'), findsOneWidget);
        expect(find.text('ALLERGIES'), findsNothing);
        await tester.tap(find.text('Cartão médico'));
        await tester.pumpAndSettle();
        expect(find.text('ALLERGIES'), findsOneWidget, reason: 'tapping the card turns it back');
      },
    );
  }
}
