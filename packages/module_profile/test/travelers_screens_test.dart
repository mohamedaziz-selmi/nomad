import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_profile/module_profile.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  testWidgets('the travelers list shows a traveler saved while it is open', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 844 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final accounts = LocalAccounts.inMemory(MemoryKeyValueStore());
    await accounts.continueOffline();
    late Database db;
    late Directory files;
    late TravelersStore store;
    await tester.runAsync(() async {
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      files = await Directory.systemTemp.createTemp('nomad_vault_widget');
      store = await TravelersStore.open(
        db,
        cipher: ProfileCipher.fromRootKey(List<int>.filled(32, 7)),
        fileDirectory: files.path,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: NomadTheme.light(),
          home: TravelersHome(store: store, accounts: accounts),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(find.text('Add yourself first, then the people you travel for.'), findsOneWidget);

    final now = DateTime.now();
    await tester.runAsync(() async {
      await store.saveTraveler(
        Traveler(id: 'trv_1', ownerId: LocalAccounts.offlineId, fullName: 'Amina QA', createdAt: now, updatedAt: now),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'the refresh must not throw (setState returning a Future)');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.text('Amina QA'), findsOneWidget);
    await tester.runAsync(() async {
      await db.close();
      await files.delete(recursive: true);
    });
  });
}
