import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_profile/module_profile.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeReminders implements DatedReminders {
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
  sqfliteFfiInit();
  final now = DateTime(2026, 11, 8, 12);

  TravelDocument passport(
    String id, {
    DateTime? expires,
    String number = 'QA5550001',
    RenewalStatus renewal = RenewalStatus.notNeeded,
    String owner = 'alice',
    String traveler = 'trv_1',
  }) => TravelDocument(
    id: id,
    ownerId: owner,
    travelerId: traveler,
    type: DocumentType.passport,
    number: number,
    issuingCountry: 'TN',
    expiresOn: expires ?? DateTime(2027, 11, 20),
    renewal: renewal,
    createdAt: now,
    updatedAt: now,
  );

  group('renewal task', () {
    final task = RenewalTask(id: 'r', ownerId: 'alice', documentId: 'd', createdAt: now, updatedAt: now);

    test('four steps in order; the first is automatic', () {
      expect(RenewalStep.values.map((s) => s.label), [
        'Expiry detected',
        'Appointment booked',
        'Application submitted',
        'New document received',
      ]);
      expect(task.done(RenewalStep.expiryDetected), isTrue);
      expect(task.reached, RenewalStep.expiryDetected);
      expect(task.status, RenewalStatus.planned);
      final booked = task.copyWith(appointmentOn: DateTime(2026, 12, 1), appointmentMinutes: 630);
      expect(booked.reached, RenewalStep.appointmentBooked);
      expect(booked.appointmentTime, '10:30');
      final submitted = booked.copyWith(submittedOn: DateTime(2026, 12, 1));
      expect(submitted.status, RenewalStatus.inProgress);
      final received = submitted.copyWith(receivedOn: DateTime(2027, 1, 5), replacementId: 'new');
      expect(received.finished, isTrue);
      expect(received.status, RenewalStatus.renewed);
      expect(received.copyWith(clearReceived: true).replacementId, isNull);
      expect(booked.copyWith(clearAppointment: true).appointmentMinutes, isNull, reason: 'no time without a date');
    });

    test('reads back from its sealed content, with defaults for missing keys', () {
      final full = task.copyWith(appointmentOn: DateTime(2026, 12, 1), appointmentMinutes: 630, notes: 'bring photos');
      final read = RenewalTask.fromParts(
        id: 'r',
        ownerId: 'alice',
        documentId: 'd',
        createdAt: now,
        updatedAt: now,
        secret: full.secretJson(),
      );
      expect(read.appointmentOn, DateTime(2026, 12, 1));
      expect(read.appointmentTime, '10:30');
      expect(read.notes, 'bring photos');
      final empty = RenewalTask.fromParts(
        id: 'r',
        ownerId: 'alice',
        documentId: 'd',
        createdAt: now,
        updatedAt: now,
        secret: const {'appointmentMinutes': 99999},
      );
      expect(empty.appointmentOn, isNull);
      expect(empty.appointmentMinutes, isNull);
      expect(empty.notes, '');
    });
  });

  group('reminders', () {
    final names = {'traveler:trv_1': 'QA Amina'};
    RenewalTask task({DateTime? appointment, int? minutes, DateTime? submitted, DateTime? received}) => RenewalTask(
      id: 'r',
      ownerId: 'alice',
      documentId: 'doc_1',
      createdAt: now,
      updatedAt: now,
      appointmentOn: appointment,
      appointmentMinutes: minutes,
      submittedOn: submitted,
      receivedOn: received,
    );

    test('the day before and the morning of the appointment, at 09:00', () {
      final planned = TravelersStore.renewalReminders(
        [(task(appointment: DateTime(2026, 12, 1), minutes: 630), passport('doc_1'))],
        names,
        now,
      );
      expect(planned.map((r) => r.id), ['doc_1@appt-1d', 'doc_1@appt-0d']);
      expect(planned.map((r) => r.at), [DateTime(2026, 11, 30, 9), DateTime(2026, 12, 1, 9)]);
      expect(planned.first.title, 'Renewal appointment tomorrow');
      expect(planned.last.title, 'Renewal appointment today');
      expect(planned.first.body, allOf(contains('QA Amina'), contains('Passport'), contains('at 10:30')));
      expect(planned.any((r) => '${r.title} ${r.body}'.contains('QA5550001')), isFalse, reason: 'never the number');
    });

    test('future dates only', () {
      // Appointment tomorrow, seen at noon: the 09:00 of the day before has passed.
      final soon = TravelersStore.renewalReminders(
        [(task(appointment: DateTime(2026, 11, 9)), passport('doc_1'))],
        names,
        now,
      );
      expect(soon.map((r) => r.id), ['doc_1@appt-0d']);
      expect(
        TravelersStore.renewalReminders([(task(appointment: DateTime(2026, 11, 8)), passport('doc_1'))], names, now),
        isEmpty,
        reason: 'this morning at 09:00 is already past',
      );
    });

    test('"Book your appointment" 90 days before expiry while no appointment is set', () {
      final planned = TravelersStore.renewalReminders(
        [(task(), passport('doc_1', expires: DateTime(2027, 11, 20)))],
        names,
        now,
      );
      expect(planned.single.id, 'doc_1@book');
      expect(planned.single.title, 'Book your appointment');
      expect(planned.single.at, DateTime(2027, 8, 22, 9));
      expect(DateTime(2027, 11, 20).difference(DateTime(2027, 8, 22)).inDays, 90);
      // Less than 90 days left: that moment has passed, nothing is planned.
      expect(
        TravelersStore.renewalReminders([(task(), passport('doc_1', expires: DateTime(2027, 1, 1)))], names, now),
        isEmpty,
      );
      // With an appointment, the nudge goes; once submitted or received, too.
      for (final t in [
        task(appointment: DateTime(2027, 6, 1)),
        task(submitted: DateTime(2026, 11, 1)),
        task(received: DateTime(2026, 11, 1)),
      ]) {
        final ids = TravelersStore.renewalReminders([(t, passport('doc_1'))], names, now).map((r) => r.id);
        expect(ids, isNot(contains('doc_1@book')));
      }
    });

    test('nothing for a finished renewal or an archived document', () {
      final appointment = DateTime(2026, 12, 1);
      expect(
        TravelersStore.renewalReminders(
          [(task(appointment: appointment, received: DateTime(2026, 11, 2)), passport('doc_1'))],
          names,
          now,
        ),
        isEmpty,
      );
      expect(
        TravelersStore.renewalReminders(
          [(task(appointment: appointment), passport('doc_1').copyWith(archivedAt: now))],
          names,
          now,
        ),
        isEmpty,
      );
    });

    test('a renewed or archived document keeps no expiry alerts', () {
      final watched = passport('doc_1');
      expect(TravelersStore.expiryReminders([watched], names, now), hasLength(6));
      expect(
        TravelersStore.expiryReminders([passport('doc_1', renewal: RenewalStatus.renewed)], names, now),
        isEmpty,
        reason: 'no 6/3/1-month alerts once renewed',
      );
      expect(TravelersStore.expiryReminders([watched.copyWith(archivedAt: now)], names, now), isEmpty);
      for (final status in [RenewalStatus.planned, RenewalStatus.inProgress]) {
        expect(TravelersStore.expiryReminders([passport('doc_1', renewal: status)], names, now), hasLength(6));
      }
    });

    test('an expired document that was renewed or archived needs no attention', () {
      final expired = passport('doc_1', expires: DateTime(2026, 1, 1));
      expect(expired.needsAttentionOn(now), isTrue);
      expect(expired.copyWith(renewal: RenewalStatus.renewed).needsAttentionOn(now), isFalse);
      expect(expired.copyWith(renewal: RenewalStatus.inProgress).needsAttentionOn(now), isTrue);
      expect(expired.copyWith(archivedAt: now).needsAttentionOn(now), isFalse);
      expect(passport('doc_1').needsAttentionOn(now), isFalse);
    });
  });

  group('store', () {
    late Database db;
    late Directory files;
    late TravelersStore store;
    late _FakeReminders reminders;
    final expiry = TravelersStore.reminderGroup('alice');
    final renewals = TravelersStore.renewalReminderGroup('alice');

    setUp(() async {
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      files = await Directory.systemTemp.createTemp('nomad_renewal_test');
      reminders = _FakeReminders();
      store = await TravelersStore.open(
        db,
        cipher: ProfileCipher.fromRootKey(List<int>.filled(32, 6)),
        fileDirectory: files.path,
        clock: () => now,
        reminders: reminders,
      );
      for (final owner in ['alice', 'bob']) {
        await store.saveTraveler(
          Traveler(
            id: owner == 'alice' ? 'trv_1' : 'trv_b',
            ownerId: owner,
            fullName: 'QA $owner',
            createdAt: now,
            updatedAt: now,
          ),
        );
      }
      await store.saveDocument(passport('doc_1'));
    });
    tearDown(() async {
      await db.close();
      if (files.existsSync()) await files.delete(recursive: true);
    });

    test('one task per document, scoped to its owner, sealed', () async {
      final first = await store.startRenewal('alice', 'doc_1');
      final again = await store.startRenewal('alice', 'doc_1');
      expect(again.id, first.id, reason: 'starting twice gives the same task');
      expect(await store.renewalTasks('alice'), hasLength(1));
      await expectLater(
        store.saveRenewalTask(
          RenewalTask(id: 'rnw_other', ownerId: 'alice', documentId: 'doc_1', createdAt: now, updatedAt: now),
        ),
        throwsA(isA<ProfileRecordException>()),
      );
      await expectLater(store.startRenewal('bob', 'doc_1'), throwsA(isA<ProfileRecordException>()));
      expect(await store.renewalTask('bob', 'doc_1'), isNull);
      expect(await store.renewalTasks('bob'), isEmpty);

      await store.saveRenewalTask(first.copyWith(notes: 'Bring two QA photos', appointmentOn: DateTime(2026, 12, 1)));
      final dump = (await db.query('profile_renewal_tasks')).toString();
      expect(dump.contains('QA photos'), isFalse);
      expect(dump.contains('2026-12-01'), isFalse);
      expect((await store.renewalTask('alice', 'doc_1'))!.notes, 'Bring two QA photos');
    });

    test('the document’s renewal status follows the task, without making versions', () async {
      var task = await store.startRenewal('alice', 'doc_1');
      expect((await store.document('alice', 'doc_1'))!.renewal, RenewalStatus.planned);
      task = await store.saveRenewalTask(task.copyWith(submittedOn: DateTime(2026, 11, 8)));
      expect((await store.document('alice', 'doc_1'))!.renewal, RenewalStatus.inProgress);
      task = await store.saveRenewalTask(task.copyWith(receivedOn: DateTime(2026, 11, 8)));
      expect((await store.document('alice', 'doc_1'))!.renewal, RenewalStatus.renewed);
      expect(await store.versions('alice', 'doc_1'), isEmpty, reason: 'the document itself was not edited');
      await expectLater(
        store.saveRenewalTask(task.copyWith(receivedOn: DateTime(2027, 1, 1))),
        throwsA(isA<ProfileRecordException>()),
        reason: 'not received in the future',
      );
      await store.deleteRenewalTask('alice', 'doc_1');
      expect(await store.renewalTask('alice', 'doc_1'), isNull);
      expect((await store.document('alice', 'doc_1'))!.renewal, RenewalStatus.notNeeded);
    });

    test('reminders are planned in their own group and follow the task', () async {
      final task = await store.startRenewal('alice', 'doc_1');
      expect(reminders.plans[renewals]!.map((r) => r.id), ['doc_1@book']);
      expect(reminders.plans[expiry], hasLength(6), reason: 'expiry alerts are separate and untouched');
      await store.saveRenewalTask(task.copyWith(appointmentOn: DateTime(2026, 12, 1)));
      expect(reminders.plans[renewals]!.map((r) => r.id), ['doc_1@appt-1d', 'doc_1@appt-0d']);
      // Planning again gives the same ids: nothing rings twice.
      await store.rescheduleExpiryAlerts('alice');
      expect(reminders.plans[renewals]!.map((r) => r.id), ['doc_1@appt-1d', 'doc_1@appt-0d']);

      final booked = (await store.renewalTask('alice', 'doc_1'))!;
      await store.saveRenewalTask(booked.copyWith(receivedOn: DateTime(2026, 11, 8)));
      expect(reminders.plans[renewals], isEmpty);
      expect(reminders.plans[expiry], isEmpty, reason: 'renewed: the 6/3/1-month alerts go');
      expect(reminders.plans[TravelersStore.renewalReminderGroup('bob')], isNull);
    });

    test('archiving is reversible; an archived document stays in the wallet but out of alerts', () async {
      await store.startRenewal('alice', 'doc_1');
      final archived = await store.setArchived('alice', 'doc_1', archived: true);
      expect(archived.archived, isTrue);
      expect(archived.archivedAt, now);
      expect(reminders.plans[expiry], isEmpty);
      expect(reminders.plans[renewals], isEmpty);
      expect((await store.documents('alice')).single.archived, isTrue, reason: 'still listed, under Archived');
      expect(await store.versions('alice', 'doc_1'), isEmpty);
      expect((await store.accessHistory('alice', 'doc_1')).first.action, DocumentAction.archived);

      final back = await store.setArchived('alice', 'doc_1', archived: false);
      expect(back.archived, isFalse);
      expect(reminders.plans[expiry], hasLength(6));
      expect(reminders.plans[renewals]!.map((r) => r.id), ['doc_1@book']);
      expect((await store.accessHistory('alice', 'doc_1')).first.action, DocumentAction.unarchived);
      await expectLater(store.setArchived('bob', 'doc_1', archived: true), throwsA(isA<ProfileRecordException>()));
    });

    test('the archive flag survives an edit; old rows without it load as in use', () async {
      await store.setArchived('alice', 'doc_1', archived: true);
      final d = (await store.document('alice', 'doc_1'))!;
      await store.saveDocument(d.copyWith(notes: 'kept for the old visa'));
      expect((await store.document('alice', 'doc_1'))!.archived, isTrue);
      final plain = passport('doc_x', number: 'QA5550009');
      expect(plain.secretJson().keys, isNot(contains('archivedAt')));
      expect(
        TravelDocument.fromParts(
          id: 'x',
          ownerId: 'alice',
          travelerId: 'trv_1',
          type: DocumentType.passport,
          createdAt: now,
          updatedAt: now,
          secret: const {'number': 'QA5550009'},
        ).archived,
        isFalse,
      );
    });

    test('a new document linked to the old one; deleting or erasing removes the task', () async {
      final task = await store.startRenewal('alice', 'doc_1');
      final fresh = await store.saveDocument(
        passport('doc_2', number: 'QA5550002', expires: DateTime(2036, 11, 1)).copyWith(replacesId: 'doc_1'),
      );
      await store.saveRenewalTask(task.copyWith(receivedOn: DateTime(2026, 11, 8), replacementId: fresh.id));
      expect((await store.document('alice', 'doc_2'))!.replacesId, 'doc_1');
      expect((await store.renewalTask('alice', 'doc_1'))!.replacementId, 'doc_2');

      await store.deleteDocument('alice', 'doc_1');
      expect(await db.query('profile_renewal_tasks'), isEmpty);

      await store.startRenewal('alice', 'doc_2');
      await store.eraseUserData('alice');
      expect(await db.query('profile_renewal_tasks'), isEmpty);
      expect(reminders.plans[renewals], isEmpty);
    });

    test('backup and restore carry renewal tasks, the archive flag and the link', () async {
      final task = await store.startRenewal('alice', 'doc_1');
      await store.saveDocument(
        passport('doc_2', number: 'QA5550002', expires: DateTime(2036, 11, 1)).copyWith(replacesId: 'doc_1'),
      );
      await store.saveRenewalTask(
        task.copyWith(
          appointmentOn: DateTime(2026, 10, 1),
          appointmentMinutes: 600,
          submittedOn: DateTime(2026, 10, 1),
          receivedOn: DateTime(2026, 11, 2),
          notes: 'QA note',
          replacementId: 'doc_2',
        ),
      );
      await store.setArchived('alice', 'doc_1', archived: true);

      final backup = ProfileBackup(store, db, iterations: 20000);
      final payload = await ProfileBackup.open(
        await backup.export('alice', 'correct horse battery'),
        'correct horse battery',
      );
      expect(ProfileBackup.summarize(payload).renewals, 1);
      final result = await backup.restore('cleo', payload);
      expect(result.renewals, 1);
      final docs = await store.documents('cleo');
      final old = docs.firstWhere((d) => d.number == 'QA5550001');
      final fresh = docs.firstWhere((d) => d.number == 'QA5550002');
      expect(old.id, isNot('doc_1'), reason: 'same phone: ids are remapped');
      expect(old.archived, isTrue);
      expect(old.renewal, RenewalStatus.renewed);
      expect(fresh.replacesId, old.id, reason: 'the link follows the new ids');
      final restored = (await store.renewalTask('cleo', old.id))!;
      expect(restored.replacementId, fresh.id);
      expect(restored.appointmentTime, '10:00');
      expect(restored.notes, 'QA note');
      expect((await store.renewalTasks('alice')).single.id, task.id, reason: 'the original is untouched');

      // Restoring again adds no second task.
      expect((await backup.restore('cleo', payload)).renewals, 0);
      expect(await store.renewalTasks('cleo'), hasLength(1));

      // A backup from before renewal tasks existed still restores.
      payload.remove('renewals');
      final legacy = await backup.restore('dana', payload);
      expect(legacy.documents, 2);
      expect(legacy.renewals, 0);
    });
  });

  group('screens', () {
    Future<void> withStore(
      WidgetTester tester,
      Future<void> Function(TravelersStore store, LocalAccounts accounts) body,
    ) async {
      tester.view
        ..physicalSize = const Size(390 * 3, 4000 * 3)
        ..devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final accounts = LocalAccounts.inMemory(MemoryKeyValueStore());
      await accounts.continueOffline();
      late Database db;
      late Directory files;
      late TravelersStore store;
      await tester.runAsync(() async {
        db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
        files = await Directory.systemTemp.createTemp('nomad_renewal_widget');
        store = await TravelersStore.open(
          db,
          cipher: ProfileCipher.fromRootKey(List<int>.filled(32, 7)),
          fileDirectory: files.path,
        );
        final today = DateTime.now();
        await store.saveTraveler(
          Traveler(
            id: 'trv_1',
            ownerId: LocalAccounts.offlineId,
            fullName: 'QA Amina',
            createdAt: today,
            updatedAt: today,
          ),
        );
      });
      await body(store, accounts);
      await tester.runAsync(() async {
        await db.close();
        await files.delete(recursive: true);
      });
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
        await tester.pumpAndSettle();
      }
    }

    const owner = LocalAccounts.offlineId;
    TravelDocument expiredPassport({RenewalStatus renewal = RenewalStatus.notNeeded}) =>
        passport('doc_1', owner: owner, expires: DateTime.now().subtract(const Duration(days: 20)), renewal: renewal);

    Widget app(Widget home, {Key? key}) => MaterialApp(key: key, theme: NomadTheme.light(), home: home);

    testWidgets('a renewed document raises no expired banner and keeps the checklist green', (tester) async {
      await withStore(tester, (store, accounts) async {
        await tester.runAsync(() => store.saveDocument(expiredPassport()));
        await tester.pumpWidget(app(TravelersHome(store: store, accounts: accounts)));
        await settle(tester);
        expect(find.text('1 document has expired.'), findsOneWidget);
        expect(find.text('Start the renewal'), findsOneWidget);

        await tester.runAsync(() => store.saveDocument(expiredPassport(renewal: RenewalStatus.renewed)));
        await settle(tester);
        expect(find.text('1 document has expired.'), findsNothing);
        expect(find.text('Start the renewal'), findsNothing);

        await tester.pumpWidget(
          app(
            TravelerScreen(store: store, accounts: accounts, ownerId: owner, travelerId: 'trv_1'),
            key: const ValueKey('traveler'),
          ),
        );
        await settle(tester);
        Icon iconFor(String label) => tester.widget<Icon>(
          find.descendant(
            of: find.ancestor(of: find.text(label), matching: find.byType(Row)).first,
            matching: find.byType(Icon),
          ),
        );
        expect(iconFor('No expired documents').icon, Icons.check_circle);
        expect(find.text('Renewed'), findsOneWidget, reason: 'the tile says so instead of "Expired"');

        await tester.runAsync(() => store.saveDocument(expiredPassport(renewal: RenewalStatus.inProgress)));
        await settle(tester);
        expect(iconFor('No expired documents').icon, Icons.radio_button_unchecked);
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('from the banner to the stepper; steps are recorded', (tester) async {
      await withStore(tester, (store, accounts) async {
        await tester.runAsync(() => store.saveDocument(expiredPassport()));
        await tester.pumpWidget(app(TravelersHome(store: store, accounts: accounts)));
        await settle(tester);
        await tester.tap(find.text('Start the renewal'));
        await settle(tester);
        for (final step in RenewalStep.values) {
          expect(find.text(step.label), findsWidgets);
        }
        expect(find.text('No appointment yet.'), findsOneWidget);
        expect(find.text('Automatic, from the expiry date.'), findsOneWidget);

        await tester.tap(find.text('Mark as submitted'));
        await settle(tester);
        expect(find.textContaining('Submitted on'), findsOneWidget);
        late RenewalTask task;
        late TravelDocument doc;
        await tester.runAsync(() async {
          task = (await store.renewalTask(owner, 'doc_1'))!;
          doc = (await store.document(owner, 'doc_1'))!;
        });
        expect(task.submittedOn, isNotNull);
        expect(doc.renewal, RenewalStatus.inProgress);

        await tester.enterText(find.byType(TextField), 'Bring two photos');
        await tester.tap(find.text('Save notes'));
        await settle(tester);
        await tester.runAsync(() async => task = (await store.renewalTask(owner, 'doc_1'))!);
        expect(task.notes, 'Bring two photos');
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('"New document received" prefills the form, links the documents and offers to archive', (tester) async {
      await withStore(tester, (store, accounts) async {
        await tester.runAsync(() async {
          await store.saveDocument(expiredPassport());
          await store.startRenewal(owner, 'doc_1');
        });
        await tester.pumpWidget(
          app(RenewalScreen(store: store, accounts: accounts, ownerId: owner, documentId: 'doc_1')),
        );
        await settle(tester);
        await tester.tap(find.widgetWithText(NomadButton, 'New document received'));
        await tester.pumpAndSettle();
        expect(find.text('New document'), findsOneWidget);
        expect(find.textContaining('This replaces Passport'), findsOneWidget);
        final form = tester.state<State<DocumentForm>>(find.byType(DocumentForm)) as dynamic;
        // ignore: avoid_dynamic_calls
        expect(form.type, DocumentType.passport, reason: 'same type');
        // ignore: avoid_dynamic_calls
        expect(form.holderKey, 'traveler:trv_1', reason: 'same holder');
        // ignore: avoid_dynamic_calls
        expect(form.country, Countries.byIso('TN'));
        // ignore: avoid_dynamic_calls
        form.number.text = 'QA5550002';
        // ignore: avoid_dynamic_calls
        form.setState(() => form.expires = DateTime(DateTime.now().year + 9, 1, 1));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Save document'));
        await tester.tap(find.text('Save document'));
        await settle(tester);
        expect(find.text('Archive the old passport?'), findsOneWidget);
        await tester.tap(find.text('Archive'));
        await settle(tester);

        late List<TravelDocument> docs;
        late RenewalTask task;
        await tester.runAsync(() async {
          docs = await store.documents(owner);
          task = (await store.renewalTask(owner, 'doc_1'))!;
        });
        final old = docs.firstWhere((d) => d.id == 'doc_1');
        final fresh = docs.firstWhere((d) => d.id != 'doc_1');
        expect(fresh.number, 'QA5550002');
        expect(fresh.replacesId, 'doc_1');
        expect(old.archived, isTrue);
        expect(old.renewal, RenewalStatus.renewed);
        expect(task.replacementId, fresh.id);
        expect(find.textContaining('Received on'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('archived documents show only under the Archived filter', (tester) async {
      await withStore(tester, (store, accounts) async {
        await tester.runAsync(() async {
          await store.saveDocument(expiredPassport());
          await store.saveDocument(
            passport('doc_2', owner: owner, number: 'QA5550002', expires: DateTime(DateTime.now().year + 9, 1, 1)),
          );
          await store.setArchived(owner, 'doc_1', archived: true);
        });
        await tester.pumpWidget(app(DocumentsScreen(store: store, accounts: accounts, ownerId: owner)));
        await settle(tester);
        expect(find.text('•••• 02 · ${_inDays(DateTime(DateTime.now().year + 9, 1, 1))}'), findsOneWidget);
        expect(find.textContaining('•••• 01'), findsNothing);
        await tester.tap(find.text('Archived (1)'));
        await settle(tester);
        expect(find.textContaining('•••• 01'), findsOneWidget);
        expect(find.textContaining('•••• 02'), findsNothing);
        expect(find.text('Archived'), findsOneWidget, reason: 'the tile says it');

        // Home: an archived expired document raises no banner.
        await tester.pumpWidget(
          app(
            TravelersHome(store: store, accounts: accounts),
            key: const ValueKey('home'),
          ),
        );
        await settle(tester);
        expect(find.textContaining('expired'), findsNothing);
        expect(find.text('1 documents'), findsOneWidget, reason: 'the wallet count leaves archived ones out');
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('the stepper does not clip at 200% text, light or dark', (tester) async {
      await withStore(tester, (store, accounts) async {
        await tester.runAsync(() async {
          await store.saveDocument(expiredPassport());
          final task = await store.startRenewal(owner, 'doc_1');
          await store.saveRenewalTask(task.copyWith(appointmentOn: DateTime(2027, 1, 5), appointmentMinutes: 630));
        });
        tester.view.physicalSize = const Size(320 * 3, 8000 * 3);
        for (final theme in [NomadTheme.light(), NomadTheme.dark()]) {
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey(theme.brightness),
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
                child: child!,
              ),
              home: RenewalScreen(store: store, accounts: accounts, ownerId: owner, documentId: 'doc_1'),
            ),
          );
          await settle(tester);
          expect(find.text('On 2027-01-05 at 10:30.'), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'no overflow in ${theme.brightness}');
          // Every action keeps a 48 dp touch target.
          for (final button in tester.widgetList<NomadButton>(find.byType(NomadButton))) {
            final size = tester.getSize(find.byWidget(button));
            expect(size.height, greaterThanOrEqualTo(48), reason: button.label);
          }
        }
      });
    });
  });
}

String _inDays(DateTime expires) {
  final today = DateTime.now();
  final left = DateTime(
    expires.year,
    expires.month,
    expires.day,
  ).difference(DateTime(today.year, today.month, today.day)).inDays;
  return 'Expires in $left days';
}
