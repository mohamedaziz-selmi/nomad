import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_groups/module_groups.dart';
import 'package:module_groups/src/groups_experience.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  Future<void> pumpGroups(WidgetTester tester, NomadSession session) async {
    tester.view
      ..physicalSize = const Size(390 * 3, 844 * 3)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    late Database db;
    await tester.runAsync(() async {
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      final repository = GroupsRepository(db);
      await repository.createGroup(
        ownerId: session.userId,
        ownerName: session.displayName,
        name: 'Lisbon walkers',
        description: '',
        destination: 'Lisbon',
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: NomadTheme.light(),
          home: GroupsExperience(repository: repository, session: ValueNotifier<NomadSession?>(session)),
        ),
      );
      // Let the SQLite reads (on the ffi isolate) finish.
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    addTearDown(() => tester.runAsync(db.close));
  }

  // Regression: the admin variant once passed three app bar actions (the bar
  // allows two), which replaced the whole Groups tab with an error screen.
  for (final role in [UserRole.admin, UserRole.traveller]) {
    testWidgets('Groups renders for a ${role.name} without errors', (tester) async {
      await pumpGroups(tester, NomadSession(userId: 'u1', displayName: 'QA', role: role));
      expect(tester.takeException(), isNull);
      expect(find.text('Join with code'), findsOneWidget);
      expect(find.text('Lisbon walkers'), findsOneWidget);
      expect(find.bySemanticsLabel('Guide administration'), role == UserRole.admin ? findsOneWidget : findsNothing);
      await tester.tap(find.text('Guides'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('No verified guides yet'), findsOneWidget);
    });
  }
}
