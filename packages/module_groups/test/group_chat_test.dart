import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_groups/module_groups.dart';
import 'package:module_groups/src/group_chat.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _me = NomadSession(userId: 'u-me', displayName: 'Amira');

void main() {
  sqfliteFfiInit();

  Future<(GroupsRepository, TravelGroup)> open(WidgetTester tester) async {
    late GroupsRepository repository;
    late TravelGroup group;
    await tester.runAsync(() async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      addTearDown(() => tester.runAsync(db.close));
      repository = GroupsRepository(db);
      group = await repository.createGroup(
        ownerId: _me.userId,
        ownerName: _me.displayName,
        name: 'Medina walkers',
        description: '',
        destination: 'Tunis',
      );
      await repository.join(group.id, userId: 'u-sam', displayName: 'Sam');
      await repository.sendMessage(
        GroupMessage(
          id: 'm1',
          groupId: group.id,
          authorId: 'u-sam',
          authorName: 'Sam',
          body: 'On se retrouve à 9h',
          createdAt: DateTime.now(),
        ),
      );
    });
    return (repository, group);
  }

  Future<void> pumpChat(
    WidgetTester tester,
    GroupsRepository repository,
    TravelGroup group, {
    GroupTranslator? translate,
  }) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: NomadTheme.light(),
          home: GroupChatPage(repository: repository, group: group, session: _me, translate: translate),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
  }

  testWidgets('the chat shows messages and sends a new one', (tester) async {
    final (repository, group) = await open(tester);
    await pumpChat(tester, repository, group);
    expect(find.text('On se retrouve à 9h'), findsOneWidget);
    expect(find.text('Sam'), findsOneWidget);
    // No translator: no translate action.
    expect(find.text('Translate'), findsNothing);

    await tester.enterText(find.byType(TextField), 'Parfait, à demain');
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Send'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    expect(find.text('Parfait, à demain'), findsOneWidget);
    final stored = await tester.runAsync(() => repository.messages(group.id, viewerId: _me.userId));
    expect(stored!.map((m) => m.body), ['On se retrouve à 9h', 'Parfait, à demain']);
  });

  testWidgets('a message from someone else can be translated, keeping the original', (tester) async {
    final (repository, group) = await open(tester);
    String? asked;
    await pumpChat(
      tester,
      repository,
      group,
      translate: (text, code) async {
        asked = '$code:$text';
        return 'See you at 9';
      },
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('Translate'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    expect(asked, 'en:On se retrouve à 9h');
    expect(find.text('See you at 9'), findsOneWidget);
    expect(find.text('On se retrouve à 9h'), findsOneWidget);
  });

  test('location sharing and saved places round-trip in the repository', () async {
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    final repository = GroupsRepository(db);
    final group = await repository.createGroup(
      ownerId: _me.userId,
      ownerName: _me.displayName,
      name: 'Medina walkers',
      description: '',
      destination: 'Tunis',
    );
    SharedLocation at(double lat) => SharedLocation(
      id: 'loc-${group.id}-${_me.userId}',
      groupId: group.id,
      userId: _me.userId,
      displayName: _me.displayName,
      latitude: lat,
      longitude: 10.18,
      updatedAt: DateTime.now(),
      sharing: true,
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
    );
    await repository.upsertSharedLocation(at(36.80));
    await repository.upsertSharedLocation(at(36.81)); // an update replaces, not duplicates
    final shared = await repository.sharedLocations(group.id, viewerId: _me.userId);
    expect(shared.single.latitude, 36.81);
    await repository.stopSharing(group.id, _me.userId);
    expect(await repository.sharedLocations(group.id, viewerId: _me.userId), isEmpty);

    const place = Attraction(
      id: 'node/1',
      name: 'Zitouna Mosque',
      description: '',
      address: 'Medina',
      category: 'Culture',
      latitude: 36.7975,
      longitude: 10.1714,
    );
    await repository.saveAttraction(place.saved(_me.userId));
    final saved = await repository.savedAttractions(_me.userId);
    expect(saved.single.name, 'Zitouna Mosque');
    await repository.removeSavedAttraction(_me.userId, saved.single.id);
    expect(await repository.savedAttractions(_me.userId), isEmpty);
  });
}
