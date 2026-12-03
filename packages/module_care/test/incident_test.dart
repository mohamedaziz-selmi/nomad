import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_care/module_care.dart';
import 'package:module_care/src/iroh/care_tools.dart';
import 'package:module_care/src/iroh/iroh_brain.dart';
import 'package:module_care/src/iroh/iroh_offline.dart';
import 'package:module_care/src/ui/health_report.dart';
import 'package:module_care/src/ui/incident_screen.dart';
import 'package:module_care/src/ui/prescription_sheet.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _t0 = DateTime(2026, 11, 1, 14, 20);
const _session = NomadSession(userId: 'u', displayName: 'Amina');

Incident _incident(String title, {String? symptoms, Severity severity = Severity.mild}) => Incident(
  id: 'i',
  userId: 'u',
  title: title,
  symptoms: symptoms,
  severity: severity,
  happenedAt: _t0,
  createdAt: _t0,
  updatedAt: _t0,
);

class _Photos implements PhotoSource {
  @override
  Future<Uint8List?> take() async => Uint8List.fromList(_png);

  @override
  Future<Uint8List?> choose() async => null;
}

/// A 1×1 PNG.
const _png = [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, //
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0,
  0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99, 0x3D, 0x1D, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
  0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];

void main() {
  group('warning signs (decision support, not a diagnosis)', () {
    const empty = CareRecord(basics: MedicalBasics(), items: [], medications: [], contacts: [], plans: []);

    test('red flags mean urgent, whatever the severity chosen', () {
      for (final (title, symptoms) in [
        ('Asthma', 'trouble breathing, inhaler not helping'),
        ('Dizzy', 'I fainted in the metro'),
        ('Fell', 'hit my head, now vomiting and confused'),
        ('Reaction', 'swollen lips after lunch'),
        ('Douleur', 'douleur à la poitrine'),
      ]) {
        final r = assessIncident(_incident(title, symptoms: symptoms), empty);
        expect(r.risk, IncidentRisk.urgent, reason: symptoms);
      }
    });

    test("one of the person's own severe allergies, named, is urgent", () {
      final card = CareRecord(
        basics: const MedicalBasics(),
        items: [
          HealthItem(
            id: 'a',
            userId: 'u',
            kind: HealthItemKind.allergy,
            name: 'Peanuts',
            severity: Severity.severe,
            createdAt: _t0,
          ),
        ],
        medications: const [],
        contacts: const [],
        plans: const [],
      );
      final r = assessIncident(_incident('Ate a cake with peanuts by mistake'), card);
      expect(r.risk, IncidentRisk.urgent);
      expect(r.reasons, ['your severe allergy to Peanuts']);
    });

    test('worth watching; and nothing read into what is not written', () {
      expect(assessIncident(_incident('Fever', symptoms: '38.5 since this morning'), empty).risk, IncidentRisk.watch);
      expect(assessIncident(_incident('Twisted ankle', severity: Severity.moderate), empty).risk, IncidentRisk.watch);
      expect(
        assessIncident(_incident('Headache after the flight'), empty).risk,
        IncidentRisk.low,
        reason: 'not a knock',
      );
      expect(assessIncident(_incident('Small cut on a finger'), empty).risk, IncidentRisk.low);
    });
  });

  test('incidents and their photos are kept, per person, and survive a restart', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('nomad-incidents-');
    final db = await databaseFactoryFfi.openDatabase('${dir.path}${Platform.pathSeparator}nomad.db');
    addTearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });
    var store = await CareStore.open(db);
    final ankle = _incident('Twisted ankle', symptoms: 'swollen', severity: Severity.moderate).copyWith(
      treatment: () => 'Ice and rest',
      status: IncidentStatus.treated,
      location: () => (latitude: 38.7124, longitude: -9.1393),
      place: () => 'Lisbon',
    );
    await store.saveIncident(ankle);
    await store.addPhoto(ankle, Uint8List.fromList(_png));
    await store.saveIncident(
      Incident(id: 'o', userId: 'someone else', title: 'Cold', happenedAt: _t0, createdAt: _t0, updatedAt: _t0),
    );

    store = await CareStore.open(db);
    final back = store.incidentsFor('u').single;
    expect(
      (back.title, back.symptoms, back.severity, back.treatment, back.status, back.place, back.latitude),
      ('Twisted ankle', 'swollen', Severity.moderate, 'Ice and rest', IncidentStatus.treated, 'Lisbon', 38.7124),
    );
    expect(store.incidentsFor('someone else').single.title, 'Cold');
    final ids = store.photoIds('i');
    expect(ids, hasLength(1));
    expect(await store.photo(ids.single), _png);

    // A photo goes with its incident; an account takes its journal with it.
    await store.deleteIncident('i');
    expect(store.photoIds('i'), isEmpty);
    expect(await store.photo(ids.single), isNull);
    await store.eraseUser('someone else');
    expect(store.incidentsFor('someone else'), isEmpty);
  });

  testWidgets('writing it down: the warning card appears as it is typed; saved with its photo', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 844 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = CareStore.inMemory();
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: IncidentScreen(store: store, userId: 'u', photos: _Photos(), clock: () => _t0),
      ),
    );
    await tester.pumpAndSettle();
    Finder field(String label) => find.descendant(
      of: find.ancestor(of: find.text(label), matching: find.byType(NomadTextField)),
      matching: find.byType(TextField),
    );
    await tester.enterText(field('In a few words'), 'Bee sting');
    await tester.pump();
    expect(find.text('Keep an eye on it'), findsOneWidget);
    await tester.enterText(field('How you feel'), 'my throat feels tight');
    await tester.pump();
    expect(find.text('This can be serious'), findsOneWidget);
    expect(find.textContaining('It is not a diagnosis'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Take a photo'), 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Take a photo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take a photo'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Remove photo 1'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Save'), 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final saved = store.incidentsFor('u').single;
    expect((saved.title, saved.symptoms), ('Bee sting', 'my throat feels tight'));
    expect(store.photoIds(saved.id), hasLength(1));
  });

  testWidgets('a report for a doctor: a PDF with the card, the entries and their photos', (tester) async {
    final store = CareStore.inMemory();
    await store.saveBasics('u', bloodType: 'O+');
    final i = _incident('Pénicilline reaction', symptoms: 'swollen lips');
    await store.saveIncident(i);
    await store.addPhoto(i, Uint8List.fromList(_png));
    late Uint8List pdf;
    await tester.runAsync(() async {
      pdf = await buildHealthReport(
        store: store,
        userId: 'u',
        incidents: store.incidentsFor('u'),
        now: _t0,
        name: 'Amina',
      );
    });
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    expect(String.fromCharCodes(pdf).contains('AtkinsonHyperlegibleNext'), isTrue, reason: 'the app font, for accents');
  });

  testWidgets('Care lists the journal, the latest first', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 844 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final store = CareStore.inMemory();
    await store.saveIncident(_incident('Fever'));
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: Scaffold(
          body: HealthJournalScreen(store: store, userId: 'u', clock: () => _t0),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Fever'), findsOneWidget);
    expect(find.text('Today, 14:20 · Mild · Ongoing'), findsOneWidget);
  });

  test('offline: "I fell" opens the journal form; places and emergency numbers are understood', () {
    final brain = OfflineBrain(medicines: () => [], plans: () => [], now: () => _t0);
    const tools = {'care_open_incident', 'care_find_nearby', 'emergency_numbers', 'care_show_doctor_card'};
    ToolCall? call(String said) => brain.understand(said, tools).calls.firstOrNull;
    expect(call('I fell on the stairs')!.args, {'what': 'I fell on the stairs'});
    expect(call('I fell on the stairs')!.name, 'care_open_incident');
    expect(brain.understand('I fainted', tools).calls, isEmpty, reason: 'serious: SOS first');
    expect(call('is there a pharmacy open near me?')!.args, {'kind': 'pharmacy', 'open_now': true});
    expect(call('nearest hospital')!.args, {'kind': 'hospital', 'open_now': false});
    expect(call('pharmacie ouverte près de moi')!.args['kind'], 'pharmacy');
    expect(call("what's the emergency number here?")!.name, 'emergency_numbers');
    expect(call('show my card to the doctor')!.name, 'care_show_doctor_card', reason: 'not a search');
  });

  testWidgets('online: he asks, then writes it in the journal after Yes', (tester) async {
    final store = CareStore.inMemory();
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
    final tool = careAssistantTools(store).singleWhere((t) => t.name == 'care_note_incident');
    final args = {
      'what': 'twisted ankle',
      'when': '2026-11-01 11:30',
      'symptoms': 'swollen, can walk',
      'severity': 'moderate',
      'treatment': 'ice',
      'status': 'treated',
    };
    expect(
      tool.confirm!(args),
      'Save to your health journal: Twisted ankle (moderate) · "swollen, can walk" · done: ice?',
    );
    final result = await tool.run(args, AssistantContext(session: _session, buildContext: ctx, now: _t0));
    expect(result.ok, isTrue);
    final saved = store.incidentsFor('u').single;
    expect(
      (saved.title, saved.happenedAt, saved.severity, saved.status),
      ('Twisted ankle', DateTime(2026, 11, 1, 11, 30), Severity.moderate, IncidentStatus.treated),
    );
  });
}
