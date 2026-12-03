import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:module_care/module_care.dart';
import 'package:module_care/src/iroh/prescription_reader.dart';
import 'package:module_care/src/ui/prescription_sheet.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

/// A fake vision model: no credits are spent in tests.
http.Client _vision(Map<String, Object?> answer, List<Map<String, Object?>> seen) => MockClient((r) async {
  seen.add({'auth': r.headers['authorization'], 'body': jsonDecode(r.body)});
  return http.Response(
    jsonEncode({
      'choices': [
        {
          'message': {'content': jsonEncode(answer)},
        },
      ],
    }),
    200,
  );
});

const _answer = {
  'is_prescription': true,
  'doctor': 'Dr. Ben Ali',
  'date': '2026-10-30',
  'note': null,
  'medicines': [
    {
      'name': 'Doliprane',
      'ingredient': 'paracetamol',
      'strength': '1000 mg',
      'dose': '1 tablet',
      'how_often': '3 times a day',
      'duration': '5 days',
      'reason': null,
      'unsure': false,
    },
    {
      'name': 'Augmentin',
      'ingredient': 'amoxicillin and clavulanic acid',
      'strength': null,
      'dose': '1 sachet',
      'how_often': '2 times a day',
      'duration': null,
      'reason': null,
      'unsure': true,
    },
  ],
};

class _Photos implements PhotoSource {
  @override
  Future<Uint8List?> take() async => Uint8List.fromList([0xFF, 0xD8, 1, 2, 3]);

  @override
  Future<Uint8List?> choose() async => Uint8List.fromList([0xFF, 0xD8, 4, 5, 6]);
}

void main() {
  test('asks the vision model for JSON, with the photo as a data URL, and reads the answer', () async {
    final seen = <Map<String, Object?>>[];
    final reader = PrescriptionReader(provider: IrohProvider.groq, apiKey: 'k-1', client: _vision(_answer, seen));
    final r = await reader.read(Uint8List.fromList([0xFF, 0xD8, 9]));

    final body = seen.single['body']! as Map<String, Object?>;
    expect(seen.single['auth'], 'Bearer k-1');
    expect(body['model'], 'qwen/qwen3.8-27b');
    expect(body['response_format'], {'type': 'json_object'});
    final parts = ((body['messages']! as List).last as Map)['content'] as List;
    expect(((parts.last as Map)['image_url'] as Map)['url'], startsWith('data:image/jpeg;base64,'));

    expect(r.doctor, 'Dr. Ben Ali');
    expect(r.medicines, hasLength(2));
    final d = r.medicines.first;
    expect(d.ingredient, 'paracetamol');
    expect(d.doseLine, '1000 mg, 1 tablet');
    expect(d.scheduleLine, '3 times a day, for 5 days');
    expect(r.medicines.last.unsure, isTrue);
  });

  test('the per-minute limit: waits the seconds asked, then reads', () async {
    var n = 0;
    final reader = PrescriptionReader(
      provider: IrohProvider.groq,
      apiKey: 'k',
      client: MockClient((r) async {
        if (n++ == 0) {
          return http.Response(
            '{"error":{"message":"Rate limit reached ... Please try again in 0.05s.","code":"rate_limit_exceeded"}}',
            429,
          );
        }
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'content': jsonEncode(_answer)},
              },
            ],
          }),
          200,
        );
      }),
    );
    final r = await reader.read(Uint8List.fromList([0xFF, 0xD8]));
    expect(n, 2);
    expect(r.medicines, hasLength(2));
  });

  test('tolerates a fenced answer and "null" strings; not a prescription is said so', () {
    final r = PrescriptionReader.parse(
      '```json\n{"is_prescription": true, "medicines": [{"name": "Ventolin", "dose": "null", "unsure": false}]}\n```',
    );
    expect(r.medicines.single.name, 'Ventolin');
    expect(r.medicines.single.dose, isNull);
    expect(PrescriptionReader.parse('{"is_prescription": false, "medicines": []}').isPrescription, isFalse);
    expect(() => PrescriptionReader.parse('no json here'), throwsA(isA<PrescriptionError>()));
    final shouted = PrescriptionReader.parse(
      '{"medicines": [{"name": "DOLIPRANE"}, {"name": "Ventolin HFA"}, {"name": "AUGMENTIN 1G"}]}',
    );
    expect(shouted.medicines.map((m) => m.name), ['Doliprane', 'Ventolin HFA', 'Augmentin 1G']);
  });

  testWidgets('photo → medicines to check (unsure ones unticked) → added to Care', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 900 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = CareStore.inMemory();
    final settings = IrohSettings(MemoryKeyValueStore(), keys: {IrohProvider.groq: 'k', IrohProvider.gemini: ''})
      ..setConsent('u', true);
    final seen = <Map<String, Object?>>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: Scaffold(
          body: PrescriptionSheet(
            store: store,
            settings: settings,
            userId: 'u',
            photos: _Photos(),
            reader: () => PrescriptionReader(provider: IrohProvider.groq, apiKey: 'k', client: _vision(_answer, seen)),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choose a picture'));
    await tester.pumpAndSettle();
    expect(find.text('2 medicines found'), findsOneWidget);
    expect(find.text('Doliprane · paracetamol'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is NomadPill && w.label == 'Hard to read: check it'), findsOneWidget);
    expect(find.text('Add 1 medicine'), findsOneWidget, reason: 'the unsure one waits to be ticked');

    await tester.tap(find.text('Add 1 medicine'));
    await tester.pumpAndSettle();
    final added = store.recordFor('u').medications.single;
    expect(added.name, 'Doliprane');
    expect(added.ingredient, 'paracetamol');
    expect(added.dose, '1000 mg, 1 tablet');
    expect(added.schedule, '3 times a day, for 5 days');
  });

  testWidgets('without consent it says where the photo goes before anything else', (tester) async {
    final settings = IrohSettings(MemoryKeyValueStore(), keys: {IrohProvider.groq: 'k', IrohProvider.gemini: ''});
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: Scaffold(
          body: PrescriptionSheet(store: CareStore.inMemory(), settings: settings, userId: 'u', photos: _Photos()),
        ),
      ),
    );
    expect(find.textContaining('the photo is sent once to Groq'), findsOneWidget);
    expect(find.text('Take a photo'), findsNothing);
    await tester.tap(find.text('Allow and continue'));
    await tester.pump();
    expect(find.text('Take a photo'), findsOneWidget);
    expect(settings.consent('u'), isTrue);
  });
}
