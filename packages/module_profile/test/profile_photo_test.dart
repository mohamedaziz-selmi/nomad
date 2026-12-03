import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_profile/module_profile.dart';
import 'package:module_profile/src/me/me_home.dart';
import 'package:module_profile/src/me/me_widgets.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A real 1×1 PNG, so `Image.memory` can decode it.
final _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

void main() {
  test('the picture is kept in the database per account, replaced, removed, and gone with the account', () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    final kv = MemoryKeyValueStore();
    var accounts = await LocalAccounts.open(db, kv, hasher: const PasswordHasher.fast());
    await accounts.signUp(name: 'Amina', email: 'amina@example.com', password: 'lisbon-2026');
    final id = accounts.all.single.id;
    expect(accounts.photoOf(id), isNull);

    var told = 0;
    accounts.addListener(() => told++);
    await accounts.setPhoto(id, _pixel);
    expect(told, 1, reason: 'screens showing the picture are rebuilt');
    await accounts.setPhoto(id, Uint8List.fromList([..._pixel, 0]));
    expect((await db.query(LocalAccounts.photosTable)).single['user_id'], id, reason: 'replaced, not added twice');

    // Read again from the database, as after the app restarts.
    accounts = await LocalAccounts.open(db, kv, hasher: const PasswordHasher.fast());
    expect(accounts.photoOf(id)!.length, _pixel.length + 1);

    await accounts.setPhoto(id, null);
    expect(accounts.photoOf(id), isNull);
    expect(await db.query(LocalAccounts.photosTable), isEmpty);
    await db.close();
  });

  testWidgets('Me: tapping the picture offers to take, choose, and (once there is one) remove', (tester) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 844 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final accounts = LocalAccounts.inMemory(MemoryKeyValueStore());
    await accounts.signUp(name: 'Amina Ben Salah', email: 'amina@example.com', password: 'lisbon-2026');
    await accounts.signIn(email: 'amina@example.com', password: 'lisbon-2026');
    await tester.pumpWidget(
      MaterialApp(
        theme: NomadTheme.light(),
        home: MeHome(accounts: accounts),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(Avatar), matching: find.byType(Image)),
      findsNothing,
      reason: 'initials until a picture is chosen',
    );

    await tester.tap(find.byType(Avatar).first);
    await tester.pumpAndSettle();
    expect(find.text('Take a photo'), findsOneWidget);
    expect(find.text('Choose from your photos'), findsOneWidget);
    expect(find.text('Remove the picture'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.runAsync(() => accounts.setPhoto(accounts.current!.id, _pixel));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(Avatar), matching: find.byType(Image)), findsOneWidget);
    await tester.tap(find.byType(Avatar).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove the picture'));
    await tester.pumpAndSettle();
    expect(accounts.photoOf(accounts.current!.id), isNull);
    expect(find.descendant(of: find.byType(Avatar), matching: find.byType(Image)), findsNothing);
  });
}
